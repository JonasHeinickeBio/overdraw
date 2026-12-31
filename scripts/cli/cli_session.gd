class_name CliSession
extends RefCounted
## The Overdraw command engine: one game, one session, no window and no printing.
##
## This is everything the headless CLI knows how to do — the command table, the
## one-shot splitter, the dispatch, the `GameState` and bot drivers — separated
## from whichever front end is carrying it.  A front end calls `run_line` (or
## `run_batch`) with a command line and gets back the exact text that command
## used to print; nothing here calls `print`, reads argv or touches a `SceneTree`,
## which is what lets `tests/test_cli_session.gd` drive a whole game with no
## engine loop at all.
##
## Two front ends share this class and must stay interchangeable:
##   `scripts/cli/cli.gd`     the dev route (`godot -s res://scripts/cli/cli.gd`),
##                            a thin printer over the text `run_line` returns.
##   `scripts/cli/cli_runner.gd`
##                            the native route inside a *running* game, for an
##                            exported binary, where `-s` is ignored (Godot 4.6
##                            demoted it to editor builds only) — see that file.
##
## Command lines (both modes) are split quote-aware: a double-quoted span is one
## argument with the quotes removed, so a seat name containing a space is
## reachable — `action "Bot 2"`.  Unquoted, a name stays a single word.
##
## In one-shot mode the arguments after `cmd` are flattened and re-grouped by
## each command's arity, so `cmd "new 1 2 42" "status"` and `cmd new 1 2 42
## status` both work and an argument may itself be a command word (`action drop`).
##
## `sim <games> <bots> [seed] [csv|jsonl]` also exports one machine-readable line
## per game (a csv `seed,winner,rounds,score_*` table or a jsonl object stream),
## printed after the human summary, for balance tuning and CI trend tracking.
##
## Runs the exact same pure rules engine (scripts/core) as the Godot UI,
## so anything an agent does here is verified game logic.

const BANNER := """
╔════════════════════════════════════════────═══╗
║   O V E R D R A W  — push-your-luck card game  ║
╚══════════════════════╤════════════════════════╝
  Type 'help' for commands. First to 200 wins.
"""

const HELP := """
commands:
  new <humans> <bots> [seed]   start a game (e.g. 'new 1 2 42'; seed 0 = random)
  status                       show full game state
  hit | h                      draw a card for the current player
  stay | s                     bank the current player's score
  action <n|name>              play pending Anchor/Squall on a player; quote a
                               name that has a space in it: action "Bot 2"
  drop                         discard the pending action
  next                         start the next round (after ROUND_END)
  auto                         bot-play the seats until a human's turn (or the
                               round ends)
  autoall                      bot-play every seat (human included), rounds too,
                               until the game is over
  profile <seat> <profile>     play that seat with the given bot profile
                               (reckless|balanced|cautious, or its letter r|b|c)
                               from its next decision
  matchup <profileA> <profileB> [--runs] <games> [seed] [fmt]
                               run N two-player bot games, A versus B, swapping
                               the dealer seat every game, and report the
                               head-to-head; each profile is a word or its letter
                               (r|b|c); games is 1-200, or up to 2000 with --runs
                               in front of it; fmt = csv|jsonl also prints
                               per-game stats
  sim <games> <bots|rbc> [seed] [fmt]
                               run N bot-only games, report results; the bots
                               slot is a seat count on the rotation (reckless,
                               balanced, cautious), one letter per seat (rbcr is
                               four seats), or a count with a pattern that cycles
                               (5rb is five seats alternating); fmt = csv|jsonl
                               also prints per-game stats
  log [n]                      show last n log lines (default 15)
  json [on|off]                also print a machine-readable JSON line per command
  help                         this text
  quit | q | exit              leave
"""

## Every command word.  The one-shot splitter uses it to tell where one command
## ends and the next begins when the arguments were not quoted.
const COMMAND_WORDS := [
	"new", "status", "hit", "h", "stay", "s", "action", "drop", "next",
	"auto", "autoall", "profile", "matchup", "sim", "log", "json", "help",
	"quit", "q", "exit",
]

## Argument slots each command has after its own word (a command that takes no
## argument is left out).  The one-shot splitter fills these before it lets the
## next command word start a new command, which is why `action drop` is one
## command — `drop` is the target — and not `action` followed by `drop`.
## `sim` reserves a fourth slot for the optional export format (`csv`/`jsonl`), a word
## that follows its three integer arguments — see EXPORT_WORDS.  Its second slot is a
## profile-slot: an integer seat count, a `r`/`b`/`c` letters token naming every seat's
## profile, or the two glued (`5rb`, five seats on a cycling pattern) — see
## `PROFILE_LETTERS` and `_seats_slot`; all three forms keep the arity the same.
## `matchup` is in NUMERIC_ARGS: its two profile slots are pinned by ARG_WORDS and
## the other slots are the optional `--runs` flag, the two integers and the optional
## export word, so a slot accepts an integer, a profile word or one of those words.
## `profile` is not numeric, like `action`: its first slot is a seat, and a name can
## be any word.
const ARG_MAX := {"new": 3, "sim": 4, "profile": 2, "matchup": 6, "log": 1,
	"action": 1, "json": 1}

## Commands whose arguments are all integers.  A command word is never an
## integer, so for these a command word always begins the next command:
## `sim 3 hit` is `sim 3` and then `hit`.  `action` is absent on purpose: its
## argument is a seat name, and a name can be any word, `drop` included.
## `sim` is listed although its second slot may be a profile letters token (`rbcr`, or
## the glued `5rb`) and its last an export word: the splitter accepts an integer, one of
## EXPORT_WORDS, or a plausible seats token for it (see `_is_argument`).
## `matchup` is listed for the same reason: two profile slots (PROFILE_WORDS or a
## PROFILE_LETTERS letter) then the optional `--runs` flag, the integers `games` and
## `seed` and an optional export word, so a slot accepts an integer or one of those.
const NUMERIC_ARGS := ["new", "sim", "matchup", "log"]

## Words `sim` and `matchup` accept in their optional export-format slot, after the
## integers.  The one-shot splitter will not let a bare `csv` or `jsonl` start a new
## command while that slot is still open, so `cmd sim 5 3 7 csv` stays one command
## even unquoted.  Only these two words: an unrecognised trailing word is not a
## format and so belongs to whatever command follows.
const EXPORT_WORDS := ["csv", "jsonl"]

## The three bot profiles, in `Bot.Profile` order, so an index in this list IS
## the enum value (see `_profile_index`).  `profile` and `matchup` take these words
## or the matching single `PROFILE_LETTERS` letter; `ARG_WORDS` uses them so an
## unrecognised word after `matchup` starts the next command instead of being
## swallowed as its `games` slot.
const PROFILE_WORDS := ["reckless", "balanced", "cautious"]

## The profile letters the CLI accepts, indexed by `Bot.Profile`: in a letters token
## like `rrbc` seat *i* runs the profile `PROFILE_LETTERS[profile]` — so `r`=reckless,
## `b`=balanced, `c`=cautious, matching `PROFILE_WORDS` order — and one of these letters
## on its own names that profile wherever a profile is asked for, which is what makes
## `profile 1 r`, `matchup r b 10` and `sim 10 rbc` the same three profiles spelled two
## ways (see `_profile_index`).  `sim`'s seats slot is the one place a letters token
## means more than one profile: a token of only these letters names every seat directly
## (one seat per letter, 2 through 8), and the glued form `5rb` puts a seat count in
## front of a pattern that then CYCLES across it — seat *i* on letter *i mod length*, so
## `5rb` is `rbrbr` — which is how a short pattern reaches more seats than it spells.
## Any other token in that slot is the plain integer seat count on the deterministic
## rotation.  `_seats_slot` reads all three forms, `_is_letters` recognises the letters
## one, and `_profile_letters` builds the same string back out of an override table,
## which is what the export's `profiles` field holds.
const PROFILE_LETTERS := "rbc"
## The longest profile letters token `sim` accepts — one letter per seat, and the
## engine seats run out at 8 (`new` allows 2–8 players).  A glued seats token is
## measured by its pattern part here, and the count in front of it has the same cap.
const PROFILE_LETTERS_MAX := 8

## The most work one `sim` command may ask for, as games × seats.  `games` and the
## seat count are each bounded on their own (1–10000 and 2–8), and their product used
## to reach 80000 seat-games in one command — measured on 4.8, 24000 of them take about
## 70 s of CPU, long enough to hang whatever CI tooling ran the command.  `matchup`
## needs no such check: `--runs` lifts its count ceiling instead of multiplying it (see
## RUNS_FLAG), so the largest run that command takes is 2000 games × 2 seats = 4000.
const MAX_SEAT_GAMES := 20000

## The flag that raises `matchup`'s per-command game ceiling.  `games` accepts
## 1..`MATCHUP_MAX_GAMES` (200) on its own; given `--runs` in the slot before it,
## games may reach `MATCHUP_RUNS_MAX` (2000) instead, which is what the per-profile
## analysis pass needed: 600 games of one pair off a single seed base, rather than
## three separate commands whose reports then have to be summed by hand.  The count
## itself stays in `games`, so the flag only lifts the guard.  `_cmd_matchup` owns
## the messages; the splitter only needs to keep the flag attached to the command
## (see ARG_WORDS and NUMERIC_ARGS).
const RUNS_FLAG := "--runs"
const MATCHUP_MAX_GAMES := 200
const MATCHUP_RUNS_MAX := 2000

## The line `_cmd_matchup` refuses with: the same one for a slot that names no
## profile, a count below 1, a negative seed and an unknown export word, so there is
## one message to match in the tests and at the terminal.  It spells the whole grammar
## the way HELP and the README table show it — `[--runs]` in front of the count, the
## export format last — because a refusal that lists three slots for a command with
## six teaches the reader to leave two of them out.  `1-200` is the ceiling on the
## positional count; a run above it is refused with the flag named (RUNS_FLAG),
## because the bare range no longer says what to do about the number typed.
const MATCHUP_USAGE := ("usage: matchup <profileA> <profileB> [--runs] <games 1-200> "
		+ "[seed 0 or positive] [csv|jsonl]")

## Commands whose argument has to be one of a fixed set of words.  Without this
## `json` has one free-form slot and eats whatever follows it, so
## `cmd json status` would be a single `json status` command (which is not a
## setting) rather than the bare toggle followed by `status`.  Only `on`/`off`
## continue a `json` command.
## `profile` is absent on purpose: its first slot is a seat, which may be a name,
## so both of its slots are free-form (like `action`'s).
## `matchup` takes its two profile words and their three letters plus the optional
## export format and the optional `--runs` flag (its integers are handled by
## NUMERIC_ARGS), so a slot accepts an integer or one of these words (see
## `_is_argument`).  The letters are spelled out rather than derived from
## `PROFILE_LETTERS` because a constant cannot call `String.split`;
## `test_the_matchup_letters_are_the_profile_letters` keeps the two in step.
const ARG_WORDS := {"json": ["on", "off"],
	"matchup": PROFILE_WORDS + ["r", "b", "c"] + EXPORT_WORDS + [RUNS_FLAG]}

## Commands that read or change the current game, so they print a JSON line when
## `json` mode is on.  `help`, `json`, `sim`, `matchup` and the quit words are meta
## or run their own games and stay human-prose only.
const JSON_COMMANDS := [
	"new", "status", "hit", "h", "stay", "s", "action", "drop", "next",
	"auto", "autoall", "profile", "log",
]

## The two lines a REPL session prints before it reads anything.  Shared so both
## front ends say it identically (a front end prints one `print` per entry).
const STARTUP_NOTICES := [
	"ready. type 'help'.  Commands are read as you pipe them in; typing by",
	"hand needs Ctrl-D to end the session (Godot cannot read a terminal live).",
]

## Where to find the commands when stdin is a regular file (see read_stdin).
const STDIN_PATH := "/dev/stdin"
## Helper used to drain stdin when it is a pipe instead of a file.
const CAT_PATH := "/bin/cat"

var state: GameState = null
var json_mode := false  ## when true, game commands also print one JSON line (see CliReport)
## Per-seat bot profile overrides for the game `state` holds, keyed by seat index,
## each value a `Bot.Profile` (`_profile_index` turns a word into one).  Empty
## means the deterministic rotation of `_bot_for`.  `_cmd_new` clears the dict: an
## override belongs to a game instance, not to the process.
var _profile_overrides := {}
## True once any command in this session reported an error (a bad argument, an
## unknown word, a phase that does not allow the move).  A front end uses it for
## its exit status; `cli.gd` keeps quitting 0 in `cmd` mode, the native route
## (`cli_runner.gd`) exits 1, so an agent can test `$?` instead of grepping.
var failed := false
var _cmd_error := ""  ## error text for the command being handled ("" = no error)
var _quit := false  ## the quit word was seen (see wants_quit)
var _lines: PackedStringArray = PackedStringArray()  ## what this command emitted


# ---------------------------------------------------------------- public API

func run_line(line: String) -> String:
	## Runs one command line and returns the text it produced: its human output,
	## plus the JSON line when `json` mode is on.  Lines are joined with "\n" and
	## the result carries NO trailing newline, so `print(run_line(x))` writes the
	## bytes one `print` per output line used to write.  "" means the command
	## printed nothing (only `quit` does that), and the caller should not print.
	_lines = PackedStringArray()
	_cmd_error = ""
	_handle(line)
	return "\n".join(_lines)


func run_batch(lines: Array[String]) -> Array[String]:
	## Runs each line in order and returns one text block per line, stopping after
	## the first line that asked to quit (so `cmd status quit status` never runs
	## the third command, exactly as the REPL drops what follows `quit`).
	var out: Array[String] = []
	for line in lines:
		out.append(run_line(line))
		if _quit:
			break
	return out


func wants_quit() -> bool:
	## True once a `quit`/`q`/`exit` line has been run in this session.
	return _quit


# ---------------------------------------------------------------- stdin + REPL text

static func read_stdin() -> PackedStringArray:
	## Commands read from stdin, as lines.
	##
	## Godot's FileAccess only opens regular files, so `./overdraw < cmds.txt`
	## can be read straight off /dev/stdin while `printf ... | ./overdraw` — a
	## pipe, the usual way to drive this — is refused with ERR_FILE_BAD_PATH.
	## Draining stdin through `cat`, which inherits our file descriptor, covers
	## the piped case (and a hand-typed session, once the user sends EOF).
	## Proved to behave the same way in an exported release binary (4.8): the
	## /dev/stdin open fails on a pipe, `/bin/cat` returns the whole stream.
	var file := FileAccess.open(STDIN_PATH, FileAccess.READ)
	if file != null:
		var lines := PackedStringArray()
		while not file.eof_reached():
			lines.append(file.get_line())
		file.close()  # release it before running the commands it held
		return lines
	var raw: Array[String] = []
	if OS.execute(CAT_PATH, [], raw) != OK or raw.is_empty():
		return PackedStringArray()
	return raw[0].split("\n")


static func repl_commands(raws: PackedStringArray) -> Array[String]:
	## The lines a REPL session should actually run: trimmed, with blanks and
	## `#` comment lines dropped (that is what makes a heredoc of commands with a
	## trailing newline work, and lets a script be annotated).
	var out: Array[String] = []
	for raw in raws:
		var line := String(raw).strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		out.append(line)
	return out


static func echo(line: String) -> String:
	## The prompt line a REPL session prints before running `line`, so a piped
	## session reads back as a transcript of itself.
	return "> " + line





# ---------------------------------------------------------------- dispatch

func _handle(line: String) -> bool:
	## Returns false to quit the session.
	var parts := split_words(line)
	var cmd := parts[0].to_lower()
	_cmd_error = ""
	match cmd:
		"quit", "q", "exit":
			_quit = true
			return false
		"help":
			_emit(HELP)
		"json":
			_cmd_json(parts)
		"new":
			_cmd_new(parts)
		"status":
			_cmd_status()
		"hit", "h":
			_cmd_hit()
		"stay", "s":
			_cmd_stay()
		"action":
			_cmd_action(parts)
		"drop":
			_cmd_drop()
		"next":
			_cmd_next()
		"auto":
			_cmd_auto(false)
		"autoall":
			_cmd_auto(true)
		"profile":
			_cmd_profile(parts)
		"matchup":
			_cmd_matchup(parts)
		"sim":
			_cmd_sim(parts)
		"log":
			_cmd_log(parts)
		_:
			_fail("unknown command '%s' — type 'help'" % cmd)
	if json_mode and JSON_COMMANDS.has(cmd):
		_emit_json(line)
	return true


func _emit(text: String) -> void:
	## One line of this command's output.  Replaces the `print` the handler used
	## to make: no separator and no newline are added here, so a multi-line
	## constant like HELP stays one entry and still prints byte-identically.
	_lines.append(text)


# ---------------------------------------------------------------- command handlers

func _cmd_new(parts: Array) -> void:
	var humans := _int_arg(parts, 1, 1)
	var bots := _int_arg(parts, 2, 2)
	var seed_val := _int_arg(parts, 3, 0)
	if humans < 1 or humans + bots < 2 or humans + bots > 8:
		_fail("usage: new <humans 1-7> <bots 0-7> [seed]  (2-8 players total)")
		return
	var names: Array[String] = []
	for i in range(humans):
		names.append("Human %d" % (i + 1))
	for i in range(bots):
		names.append("Bot %d" % (i + 1))
	# A new table starts from the default profile rotation: an override set by
	# `profile` belongs to the game it was typed into, not to this process.
	_profile_overrides = {}
	state = GameState.new()
	state.start_game(names, seed_val)
	_emit("Game started: %s" % ", ".join(names))
	_print_turn_prompt()


func _cmd_status() -> void:
	if state == null:
		_fail("no game — use 'new 1 2' first")
		return
	_emit("--- Round %d | phase: %s | deck: %d left ---" % [
		state.round_number, _phase_name(), state.deck.size()])
	for i in range(state.players.size()):
		var p := state.players[i]
		var marker := ">>" if i == state.current else "  "
		var cards := []
		for c in p.round_cards:
			cards.append(c.display_name())
		var extras := []
		if p.parachute_held:
			extras.append("parachute")
		if p.overdraw:
			extras.append("OVERDRAW")
		_emit("%s [%d] %-9s total=%-4d %-10s round=[%s]%s" % [
			marker, i, p.name, p.total_score, p.status_text(),
			", ".join(cards), (" (%s)" % ", ".join(extras)) if not extras.is_empty() else ""])
	if state.pending_action != null:
		_emit("PENDING ACTION: %s — choose target with 'action <n>' or 'drop'" %
			state.pending_action.display_name())
	if state.phase == GameState.Phase.GAME_OVER:
		_emit("*** %s WINS with %d! ***" % [state.players[state.winner].name,
			state.players[state.winner].total_score])


func _cmd_hit() -> void:
	if not _require_turn():
		return
	# hit() hands the turn over, so remember who drew before printing about it.
	var actor := state.players[state.current]
	var r := state.hit()
	var c: Card = r["card"]
	if c == null:
		_emit("%s: the deck is exhausted — no card to draw." % actor.name)
	elif r["busted"]:
		_emit("%s drew %s — BUST! Round lost." % [actor.name, c.display_name()])
	elif r["survived_parachute"]:
		_emit("%s drew %s — Parachute saved them!" % [actor.name, c.display_name()])
	elif r["pending"]:
		_emit("%s drew %s — choose a target with 'action <n>' or 'drop'" % [
			actor.name, c.display_name()])
	else:
		var msg := "%s drew %s" % [actor.name, c.display_name()]
		if r["overdraw"]:
			msg += " — OVERDRAW! (+%d)" % Card.OVERDRAW_BONUS
		_emit(msg)
	_print_turn_prompt()


func _cmd_stay() -> void:
	if not _require_turn():
		return
	var p := state.players[state.current]
	state.stay()
	_emit("%s banks %d." % [p.name, p.round_score()])
	_print_turn_prompt()


func _cmd_action(parts: Array) -> void:
	if state == null or state.phase != GameState.Phase.ACTION_PENDING:
		_fail("no pending action")
		return
	var target := -1
	var auto_selected := false
	if parts.size() > 1:
		target = _seat_index(state.players, String(parts[1]))
	else:
		target = Bot.choose_action_target(state, state.current)
		auto_selected = true
	# The engine asserts on a target that is out of the round, so check here.
	var t: PlayerState = null
	if target >= 0 and target < state.players.size():
		t = state.players[target]
	if t == null or target == state.current or not state.is_player_in_turn(t):
		_fail("bad target — players still in play: %s" % _active_indices())
		return
	# Only announce the auto-picked target once the action really gets played.
	if auto_selected:
		_emit("(auto-target: %s — highest projected score)" % t.name)
	var r := state.use_action_on(target)
	var card: Card = r["card"]
	var tname: String = state.players[r["target"]].name
	if card.kind == Card.Kind.ANCHOR:
		_emit("Anchor! %s is forced to bank." % tname)
	else:
		_emit("Squall! %s must draw 3:" % tname)
		for line in _squall_draw_lines(r["results"], tname):
			_emit(line)
	_print_turn_prompt()


func _cmd_drop() -> void:
	if state == null or state.phase != GameState.Phase.ACTION_PENDING:
		_fail("no pending action")
		return
	state.discard_action()
	_emit("Action dropped.")
	_print_turn_prompt()


func _cmd_next() -> void:
	if state == null:
		_fail("no game")
		return
	if state.phase != GameState.Phase.ROUND_END:
		_fail("round is not over (phase: %s)" % _phase_name())
		return
	state.next_round()
	_emit("--- Round %d begins ---" % state.round_number)
	_print_turn_prompt()


func _cmd_auto(do_all: bool) -> void:
	if state == null:
		_fail("no game")
		return
	var guard := 0
	while guard < 1000:
		guard += 1
		match state.phase:
			GameState.Phase.TURN:
				if not do_all and not state.players[state.current].name.begins_with("Bot"):
					_print_turn_prompt()
					return
				_bot_turn()
			GameState.Phase.ACTION_PENDING:
				_bot_action()
			GameState.Phase.ROUND_END:
				if do_all:
					state.next_round()
					_emit("--- Round %d begins ---" % state.round_number)
				else:
					_emit("Round %d over — type 'next' for the next round." % state.round_number)
					_cmd_status()
					return
			GameState.Phase.GAME_OVER:
				_emit("*** %s WINS with %d! ***" % [state.players[state.winner].name,
					state.players[state.winner].total_score])
				return
			_:
				return
	_emit("auto: iteration limit reached")


func _bot_turn() -> void:
	var idx := state.current
	var bot := _bot_for(idx, _profile_overrides)
	if bot.decide_hit(state, idx):
		var r := state.hit()
		var c: Card = r["card"]
		if c == null:
			_emit("[bot] %s finds the deck exhausted" % state.players[idx].name)
		elif r["busted"]:
			_emit("[bot] %s drew %s — BUST!" % [state.players[idx].name, c.display_name()])
		else:
			_emit("[bot] %s drew %s" % [state.players[idx].name, c.display_name()])
	else:
		var p := state.players[idx]
		state.stay()
		_emit("[bot] %s stays with %d" % [p.name, p.round_score()])


func _bot_action() -> void:
	var card: Card = state.pending_action
	var target := Bot.choose_action_target(state, state.current)
	if target < 0:
		state.discard_action()
		_emit("[bot] %s drops the %s" % [state.players[state.current].name, card.display_name()])
		return
	var r := state.use_action_on(target)
	_emit("[bot] %s plays %s on %s" % [state.players[state.current].name,
		card.display_name(), state.players[target].name])
	if card.kind == Card.Kind.SQUALL:
		# Same per-draw breakdown the human 'action' handler prints, so a bot's
		# Squall carries the identical ' — discarded' marker in the transcript.
		for line in _squall_draw_lines(r["results"], state.players[target].name):
			_emit(line)


static func _bot_for(idx: int, overrides: Dictionary = {}) -> Bot:
	## The bot for seat `idx`: the profile named in `overrides` when it holds one,
	## otherwise the deterministic rotation reckless/balanced/cautious.  The
	## interactive bot drivers pass the session's `_profile_overrides` (what
	## `profile` sets); `sim` passes nothing, so its default table is the rotation,
	## and `matchup` passes the two profiles it is comparing.  Static so the sim's
	## pure play loop (`_run_sim_game`) can reach it without a live CLI session.
	if overrides.has(idx):
		return Bot.from_profile(overrides[idx])
	var profiles := [Bot.Profile.RECKLESS, Bot.Profile.BALANCED, Bot.Profile.CAUTIOUS]
	return Bot.from_profile(profiles[idx % profiles.size()])


func _cmd_profile(parts: Array) -> void:
	## Override the bot profile used for one seat of the current game.  The override
	## is read on every decision (`_bot_turn` passes `_profile_overrides` to
	## `_bot_for`), so it takes effect from that seat's next decision rather than
	## undoing anything already on the table, and `_cmd_new` clears it with the game
	## it belonged to.  The profile is spelled either way `_profile_index` reads one —
	## the word, or its `PROFILE_LETTERS` letter — which is the same vocabulary
	## `matchup`'s two profile slots and `sim`'s seats slot take.
	if state == null:
		_fail("no game — use 'new 1 2' first")
		return
	if parts.size() < 3:
		_fail("usage: profile <seat> <reckless|balanced|cautious|r|b|c>")
		return
	var seat := _seat_index(state.players, String(parts[1]))
	if seat < 0 or seat >= state.players.size():
		_fail("bad seat — seat indices are: %s" % _seat_indices())
		return
	var name := state.players[seat].name
	if not name.begins_with("Bot"):
		# The same `Bot`-prefix test `auto` uses to decide who is bot-driven, so a
		# human seat cannot be quietly handed to a bot.
		_fail("seat %d is a human (%s) — 'profile' only drives bot seats" % [seat, name])
		return
	var prof := _profile_index(String(parts[2]))
	if prof < 0:
		_fail("bad profile — profiles are: %s" % ", ".join(PROFILE_WORDS))
		return
	var was := int(_profile_overrides.get(seat, seat % PROFILE_WORDS.size()))
	_profile_overrides[seat] = prof
	_emit("Seat %d (%s) will play %s (was %s) from its next decision." % [
		seat, name, PROFILE_WORDS[prof], PROFILE_WORDS[was]])


func _cmd_sim(parts: Array) -> void:
	var games := _int_arg(parts, 1, 10)
	# Slot 2 is a profile-slot: an integer seat count (the seats then run the
	# deterministic rotation `_bot_for` gives them), a letters token naming every seat
	# directly, one PROFILE_LETTERS character each — `rbcr` is four seats: reckless,
	# balanced, cautious, reckless — or the two glued, `5rb`, a seat count in front of
	# a pattern that cycles across it (five seats: r, b, r, b, r).  Lowercased once,
	# because every other CLI argument is case-insensitive too.
	var slot := String(parts[2]).to_lower() if parts.size() > 2 else ""
	var seed_val := _int_arg(parts, 3, 0)
	# Optional 4th argument (a word, so it is taken as-is): the export format.
	var fmt := String(parts[4]).to_lower() if parts.size() > 4 else ""
	if not fmt.is_empty() and not EXPORT_WORDS.has(fmt):
		_fail("usage: sim <games 1-10000> <bots 2-8> [seed] [csv|jsonl]")
		return
	var overrides := {}
	var seats := _seats_slot(slot)
	# An empty slot parses to nothing at all, which is why the integer read below is
	# still the fallback: `sim 12` is twelve games on three seats, as it always was.
	var bots := int(seats.get("bots", _int_arg(parts, 2, 3)))
	var pattern := String(seats.get("pattern", ""))
	if not pattern.is_empty():
		# Both letters forms land here: a plain token (count = length, pattern = the
		# token) and the glued one (count given, pattern cycling).  So a batch of
		# `sim 300 rrbc 7` compares three reckless seats against one balanced and one
		# cautious without a second command, and `sim 300 6rrbc 7` runs that pattern
		# over six seats.  `bots` still has to clear the 2..8 guard below, which is
		# what rejects a lone `r` and an over-long count alike.
		for i in range(bots):
			overrides[i] = PROFILE_LETTERS.find(pattern[i % pattern.length()])
	elif seats.is_empty() and not slot.is_empty() and not EXPORT_WORDS.has(slot):
		# Neither kind the slot takes: a typo like `rbx` or `turbo`.  (`seats` is empty
		# only when the token is no form the slot accepts, which includes an integer,
		# so the old `is_valid_int()` test is implied and need not be repeated here.)
		# One clean error naming both forms, instead of falling back to the default 3
		# seats and reporting a game the reader did not ask for.  (`csv`/`jsonl` here
		# is the export word in the wrong slot, which the positional read below has
		# always ignored; it is not this command's business to reinterpret.)
		_fail("usage: sim <games 1-10000> <bots 2-8 or profiles like rbcr> "
				+ "[seed] [csv|jsonl]")
		return
	if games < 1 or games > 10000 or bots < 2 or bots > 8 or seed_val < 0:
		_fail("usage: sim <games 1-10000> <bots 2-8> [seed 0 or positive]")
		return
	if not _within_volume(games, bots):
		# Past the per-slot guards, and the run would still be a product of the two:
		# 10000 games of 8 seats is 80000 games' worth of play in one command.  Named
		# as its own refusal because `usage:` would tell the reader nothing — every
		# number they typed is individually in range.
		_fail(("sim: %d games × %d seats is over the %d seat-games per command — "
				+ "fewer games or fewer seats") % [games, bots, MAX_SEAT_GAMES])
		return
	# Seed every game off a single base so the N games in one run all differ, and
	# refuse a negative seed above: game i is seeded `base + i`, so a base below
	# zero crosses `0`, which start_game reads as "reseed from the clock" and the
	# run stops replaying from the seed it prints.  `_seed_base` holds the rule,
	# including why `0` is resolved here rather than passed through (1f9bc26).
	var base: int = _seed_base(seed_val)
	var wins := {}
	var completed := 0  ## games that actually reached GAME_OVER
	var rounds_total := 0
	var scores_total := 0
	var rows: Array = []  ## per-game stats, one dict each (built only when exporting)
	for g in range(games):
		var names: Array[String] = []
		for i in range(bots):
			names.append("Bot %d" % (i + 1))  # same 1-based names as `new`
		var s := GameState.new()
		s.start_game(names, base + g)
		# Play the whole game out, capturing each round's per-seat outcome, and
		# build its export row.  `_run_sim_game` mutates `s` to GAME_OVER (see it).
		# `overrides` is empty for an integer seat count, so the plain form of this
		# command keeps playing the rotation it always did, byte for byte.
		var row := _run_sim_game(s, base + g, overrides)
		if s.phase == GameState.Phase.GAME_OVER:
			completed += 1
			wins[s.winner] = wins.get(s.winner, 0) + 1
			rounds_total += s.round_number
			for p in s.players:
				scores_total += p.total_score
		if not fmt.is_empty():
			rows.append(row)
	# The table line names the seat count; a letters batch names the composition
	# too, so the reader can tell `rbcr` from `cbrb` without the export.
	var table := "%d bots" % bots
	if not overrides.is_empty():
		table = "%d bots (%s)" % [bots, _profile_letters(overrides, bots)]
	_emit(_summary_line("sim", games, completed, bots, rounds_total, scores_total,
		table))
	for i in range(bots):
		_emit("  Bot %d: %d wins" % [i + 1, wins.get(i, 0)])
	# Machine-readable block, printed after the human summary so the summary stays
	# the stable head of the stream and the export is a self-contained tail.
	if not fmt.is_empty():
		for line in _export_block(fmt, rows, bots):
			_emit(line)


func _cmd_matchup(parts: Array) -> void:
	## Head-to-head between two bot profiles: `games` two-player, bot-only games,
	## profileA versus profileB, reported per *side* rather than per seat because
	## the seats swap.  Runs its own games off its own seed base, exactly like
	## `sim`, so the session's current game (if there is one) is untouched, and
	## `csv`/`jsonl` prints the same per-game tail `sim` does (see `_export_block`),
	## one row per game, so a long run can be plotted instead of read off five lines.
	## Each profile slot takes either spelling `_profile_index` reads — the word or
	## the letter, so `matchup r b 10` and `matchup reckless balanced 10` are the same
	## command, which is what makes the three profile commands symmetric.  A multi-
	## letter token (`rb`) is not a profile, and stays a refusal.
	var prof_a := _profile_arg(parts, 1)
	var prof_b := _profile_arg(parts, 2)
	# `--runs` sits in front of the count and lifts the ceiling on it (see
	# RUNS_FLAG); it shifts the two optional slots after `games` one word along, so
	# `--runs 600 42 csv` and a plain `600 42 csv` read the same three values.
	var flagged := parts.size() > 3 and String(parts[3]).to_lower() == RUNS_FLAG
	var off := 1 if flagged else 0
	var games := _int_arg(parts, 3 + off, 0)  # 0 is out of bounds, so `games` is required
	var seed_val := _int_arg(parts, 4 + off, 0)
	var fmt := String(parts[5 + off]).to_lower() if parts.size() > 5 + off else ""
	var ceiling := MATCHUP_RUNS_MAX if flagged else MATCHUP_MAX_GAMES
	if prof_a < 0 or prof_b < 0 or games < 1 or seed_val < 0:
		_fail(MATCHUP_USAGE)
		return
	if games > ceiling:
		# Over the count this command was willing to take before the flag existed:
		# name the flag, since the bare range no longer says what to do about the
		# number typed.  Given the flag, the same number is simply past its ceiling.
		if flagged:
			_fail("%s — '%s' takes at most %d games" % [
				MATCHUP_USAGE, RUNS_FLAG, MATCHUP_RUNS_MAX])
		else:
			_fail("%s — or '%s' before the count, up to %d games" % [
				MATCHUP_USAGE, RUNS_FLAG, MATCHUP_RUNS_MAX])
		return
	if not fmt.is_empty() and not EXPORT_WORDS.has(fmt):
		_fail(MATCHUP_USAGE)
		return
	# One base, offset per game, for the same reason `sim` does it (see `_cmd_sim`):
	# passing 0 to `start_game` per game would reseed from the clock every time.
	var base: int = _seed_base(seed_val)
	var wins := [0, 0]  ## wins per side, by input order: 0 = profileA, 1 = profileB
	var dealt := [0, 0]  ## games each side held the dealer seat
	var completed := 0  ## games that actually reached GAME_OVER
	var rounds_total := 0
	var scores_total := 0
	var rows: Array = []  ## per-game stats, one dict each (built only when exporting)
	for g in range(games):
		# Even games give the dealer seat to A, odd games to B (see
		# `_matchup_overrides`), so an odd `games` leaves A one game up on it —
		# which is why the report prints the split rather than claiming it is even.
		var seat_a := 0 if g % 2 == 0 else 1
		var overrides := _matchup_overrides(prof_a, prof_b, g)
		var names: Array[String] = ["Bot 1", "Bot 2"]  # same 1-based names as `new`
		var s := GameState.new()
		s.start_game(names, base + g)
		# `_run_sim_game` plays the whole game out and mutates `s` to GAME_OVER
		# (or leaves it short, when the guard fires); the row it returns is what
		# `sim` exports, and matchup exports the same shape with its `profiles`
		# field naming which side is where this game.
		var row := _run_sim_game(s, base + g, overrides)
		dealt[seat_a] += 1
		if s.phase != GameState.Phase.GAME_OVER:
			if not fmt.is_empty():
				rows.append(row)  # still one row per game, as `sim` does
			continue
		completed += 1
		rounds_total += s.round_number
		for p in s.players:
			scores_total += p.total_score
		wins[0 if s.winner == seat_a else 1] += 1
		if not fmt.is_empty():
			rows.append(row)
	# The averages, rounding and wording are `sim`'s (`_summary_line`); only the
	# table field differs, and it names the profiles in input order.
	_emit(_summary_line("matchup", games, completed, 2, rounds_total, scores_total,
		"A=%s vs B=%s" % [PROFILE_WORDS[prof_a], PROFILE_WORDS[prof_b]]))
	_emit("  A (%s): %d wins" % [PROFILE_WORDS[prof_a], wins[0]])
	_emit("  B (%s): %d wins" % [PROFILE_WORDS[prof_b], wins[1]])
	_emit("  drawn/unfinished: %d" % (games - completed))
	_emit("  seat swap: A dealt %d games, B dealt %d (odd games flip the sides)" % [
		dealt[0], dealt[1]])
	_emit("  seed: %d" % base)
	# Machine-readable block, after the human report, exactly like `sim`: the
	# summary stays the stable head of the stream.
	if not fmt.is_empty():
		for line in _export_block(fmt, rows, 2):
			_emit(line)


static func _matchup_overrides(prof_a: int, prof_b: int, game: int) -> Dictionary:
	## Who plays which seat for one `matchup` game.  Seat 0 is round 1's dealer and
	## therefore acts first (see `GameState.next_round`), which is an advantage, so
	## even games hand it to profileA and odd games to profileB: over a run the edge
	## cancels instead of being credited to whichever profile the user typed first.
	## A seam so a test can pin the parity rule without playing the games.
	return {0: prof_a, 1: prof_b} if game % 2 == 0 else {0: prof_b, 1: prof_a}


## Static helpers for the sim export: pure functions of state, so a GUT test can
## play a game, capture its outcomes and build a csv/jsonl block without driving
## the CLI SceneTree loop (`_cmd_sim` calls exactly these).

static func _run_sim_game(s: GameState, game_seed: int,
		overrides: Dictionary = {}) -> Dictionary:
	## Play `s` to GAME_OVER with the per-seat bots (`_bot_for`, with `overrides`
	## applied — empty for `sim`'s rotation, the letters table for a profile-slot
	## batch like `sim 300 rbcr`, and the two compared profiles for `matchup`),
	## recording each round's per-seat outcome (busts/overdraws) as it ends, and
	## return the game's export row (see _sim_stats_row).  Mutates `s`; a game that
	## somehow hits the guard still returns a row (winner == -1), so N games give
	## N rows.
	var busts := []  ## per-seat rounds-busted count, across the whole game
	var ods := []  ## per-seat rounds-with-overdraw count
	for _i in range(s.players.size()):
		busts.append(0)
		ods.append(0)
	var guard := 0
	while s.phase != GameState.Phase.GAME_OVER and guard < 100000:
		guard += 1
		match s.phase:
			GameState.Phase.TURN:
				if _bot_for(s.current, overrides).decide_hit(s, s.current):
					s.hit()
				else:
					s.stay()
				if s.pending_action != null:
					var t := Bot.choose_action_target(s, s.current)
					if t >= 0:
						s.use_action_on(t)
					else:
						s.discard_action()
			GameState.Phase.ACTION_PENDING:
				var t := Bot.choose_action_target(s, s.current)
				if t >= 0:
					s.use_action_on(t)
				else:
					s.discard_action()
			GameState.Phase.ROUND_END:
				# Record the round that just ended before next_round() clears the
				# per-seat round flags.
				_count_round_outcome(s, busts, ods)
				s.next_round()
			_:
				break
	if s.phase == GameState.Phase.GAME_OVER:
		# The last round ended in GAME_OVER, so the ROUND_END branch never ran for
		# it; the round flags are still intact here.
		_count_round_outcome(s, busts, ods)
	return _sim_stats_row(game_seed, s, busts, ods,
			_profile_letters(overrides, s.players.size()))


static func _count_round_outcome(s: GameState, busts: Array, ods: Array) -> void:
	## Add this round's per-seat outcomes to the running tallies `busts`/`ods`.
	## Must be called at ROUND_END before next_round(), and once at GAME_OVER: the
	## engine's round flags (busted, overdraw) still hold the finishing round's
	## values there and are only cleared by the next round's reset.  It reads state,
	## not the hit()/stay() result dicts, so a deck-exhausted draw (whose result has
	## card == null) is irrelevant here.
	for i in range(s.players.size()):
		if s.players[i].busted:
			busts[i] += 1
		if s.players[i].overdraw:
			ods[i] += 1


static func _sim_stats_row(game_seed: int, s: GameState, busts: Array,
		ods: Array, profiles: String) -> Dictionary:
	## One game reduced to its export record.  `scores` is each seat's final total;
	## `busts` and `overdraws` are the per-seat tallies `_count_round_outcome` built.
	## `profiles` is the letters form of who played which seat (`_profile_letters`),
	## so a row from a mixed batch says what its seat numbers meant — the column is
	## there for a plain `sim 5 3` too ("rbc", the rotation), which keeps every row
	## of an export the same shape.  A game that never reached GAME_OVER (only the
	## guard could cause that) records winner == -1 but still gets a row, so N games
	## always produce N rows.
	var scores: Array = []
	for p in s.players:
		scores.append(p.total_score)
	return {
		"seed": game_seed,
		"winner": s.winner,
		"rounds": s.round_number,
		"scores": scores,
		"busts": busts,
		"overdraws": ods,
		"profiles": profiles,
	}


static func _csv_header(bots: int) -> String:
	## `seed,winner,rounds,` then one `score_<seat>` column per seat (0-based), then
	## the `profiles` column (see `_sim_stats_row`).
	var cols := PackedStringArray(["seed", "winner", "rounds"])
	for i in range(bots):
		cols.append("score_%d" % i)
	cols.append("profiles")
	return ",".join(cols)


static func _stats_line_csv(row: Dictionary) -> String:
	## One csv row: the three scalar columns, the per-seat scores, then the profile
	## letters.  No quoting is needed: every score is an integer and `profiles` is
	## letters from PROFILE_LETTERS, so no field can hold a comma.
	var fields: Array = [row["seed"], row["winner"], row["rounds"]]
	fields.append_array(row["scores"])
	fields.append(row["profiles"])
	var cols := PackedStringArray()
	for x in fields:
		cols.append(str(x))
	return ",".join(cols)


static func _stats_line_jsonl(row: Dictionary) -> String:
	## One jsonl record: the whole row as a single compact JSON line, the same
	## style as CliReport's per-command snapshot (see report.gd).
	return JSON.stringify(row)


func _cmd_log(parts: Array) -> void:
	if state == null:
		_fail("no game")
		return
	var n := _int_arg(parts, 1, 15)
	var start := maxi(0, state.log.size() - n)
	for i in range(start, state.log.size()):
		_emit("  " + state.log[i])  # what print("  ", line) used to write


func _cmd_json(parts: Array) -> void:
	## Toggles or sets machine-readable JSON mode.  Bare `json` flips it, so
	## `json on` / `json off` are explicit and repeatable.
	if parts.size() > 1:
		match parts[1].to_lower():
			"on":
				json_mode = true
			"off":
				json_mode = false
			_:
				_fail("usage: json [on|off]")
				return
	else:
		json_mode = not json_mode
	_emit("JSON output: %s" % ("on" if json_mode else "off"))


# ---------------------------------------------------------------- helpers


static func split_words(line: String) -> PackedStringArray:
	## Split a command line into words: spaces separate them (runs of them count
	## as one, exactly as the plain split this replaced did), except that a
	## double-quoted span is one word with the quotes dropped — which is how a
	## seat name containing a space reaches a command (`action "Bot 2"`).
	## An unbalanced quote just runs to the end of the line.
	var words := PackedStringArray()
	var word := ""
	var quoted := false
	var started := false
	for i in line.length():
		var ch: String = line[i]
		if ch == '"':
			quoted = not quoted
			started = true  # `""` is an empty argument, but an argument
		elif ch == " " and not quoted:
			if started:
				words.append(word)
			word = ""
			started = false
		else:
			word += ch
			started = true
	if started:
		words.append(word)
	return words


static func _join_words(words: PackedStringArray) -> String:
	## `split_words` in reverse: an argument that holds a space, or is empty, goes
	## back out quoted, so the line `_handle` reads splits into the same words
	## again.  No argument can hold a quote character (split_words drops them all),
	## so wrapping in `"` is always safe here.
	var out := PackedStringArray()
	for word in words:
		if word == "" or " " in word:
			out.append('"%s"' % word)
		else:
			out.append(word)
	return " ".join(out)


static func command_lines(tokens: PackedStringArray) -> Array[String]:
	## Groups the one-shot arguments after `cmd` into command lines.  Where a
	## command ends is decided by the words, not by the shell's quoting, so all
	## three of these start a game and then show it —
	##   ./overdraw cmd "new 1 2 42" "status"
	##   ./overdraw cmd "new 1 2 42 status"
	##   ./overdraw cmd new 1 2 42 status
	## The words are flattened (a double-quoted span inside one is still a single
	## word), then each command takes the following words as its arguments up to
	## its arity (see ARG_MAX): a word starts a new command only once the current
	## one is complete, so an argument that happens to be a command word survives
	## (`action drop`).  An unknown command swallows the words up to the next
	## command word, so `_handle` reports it exactly once.
	var words := PackedStringArray()
	for token in tokens:
		words.append_array(split_words(token))
	var lines: Array[String] = []
	var current := PackedStringArray()
	var slots := 0  ## argument slots left for the command in `current`
	var numeric := false  ## ... whether each of them has to be an integer, ...
	var picks: Array = []  ## ... or one of a fixed set of words (see ARG_WORDS)
	var letters := false  ## ... or a `sim` profile-slot word (see `_is_profile_token`)
	for word in words:
		if current.is_empty() or not _is_argument(word, slots, numeric, picks, letters):
			if not current.is_empty():
				lines.append(_join_words(current))
			current = PackedStringArray([word])
			var lower := word.to_lower()
			if COMMAND_WORDS.has(lower):
				slots = int(ARG_MAX.get(lower, 0))
				numeric = NUMERIC_ARGS.has(lower)
				# `sim` has integer slots, a profile letters slot and a trailing
				# export word, so its open slots take any of the three (not an
				# ARG_WORDS pick).  No command word is made only of PROFILE_LETTERS
				# characters, so accepting a letters token here cannot hide the
				# start of the next command.
				picks = EXPORT_WORDS if lower == "sim" else ARG_WORDS.get(lower, [])
				letters = lower == "sim"
			else:
				slots = -1  # unknown command: take its words as they come
				numeric = false
				picks = []
				letters = false
			continue
		current.append(word)
		if slots > 0:
			slots -= 1
	if not current.is_empty():
		lines.append(_join_words(current))
	return lines


static func _is_argument(word: String, slots: int, numeric: bool,
		picks: Array, letters: bool = false) -> bool:
	## Whether `word` continues the command being assembled instead of starting
	## a new one.  `slots` < 0 marks an unknown command, which takes anything up
	## to the next command word; `slots` == 0 means the command is complete;
	## `numeric` and `picks` narrow what an open slot accepts.  A command with
	## both (`sim`: integers then one export word) accepts either kind per slot.
	## `letters` adds the third kind: a plausible profile-slot word, which is how
	## `sim`'s `rbcr` argument (and a typo like `rbx`, so that it can be refused with
	## one clean usage error) reaches `_cmd_sim` instead of starting a new command.
	## See `_is_profile_token`.
	if slots < 0:
		return not COMMAND_WORDS.has(word.to_lower())
	if slots == 0:
		return false
	if letters and _is_profile_token(word):
		return true
	if not picks.is_empty():
		return (word.is_valid_int() and numeric) or picks.has(word.to_lower())
	if numeric:
		return word.is_valid_int()
	return true


static func _is_profile_token(word: String) -> bool:
	## Whether an open `sim` slot may hold `word`: anything that could be a profile
	## slot entry rather than the next command — a short word that is not one of
	## `COMMAND_WORDS`.  That is deliberately wider than `_seats_slot`, which only
	## accepts the valid forms: grouping a typo like `rbx` with the command is what
	## lets `_cmd_sim` answer it with the one usage error it deserves, where leaving
	## it to the splitter would play a default 3-bot game and then report a bogus
	## command.  A real command word is never swallowed, so `sim 3 hit` still groups
	## as `sim 3` and then `hit`.
	if word.length() == 0 or word.length() > PROFILE_LETTERS_MAX:
		return false
	if COMMAND_WORDS.has(word.to_lower()):
		return false
	var lower := word.to_lower()
	if lower.is_valid_identifier():
		return true
	# The glued seats form (`5rb`) is the one shape the slot takes that is not an
	# identifier, because it starts with its digit count.  A typo of the same shape
	# (`5rbx`) belongs with the command for the same reason `rbx` does, so the test
	# here is the shape rather than `_seats_slot`'s stricter answer: digits, then a
	# word.  Left out, the splitter would break the line and `_cmd_sim` never gets
	# to refuse the token it was actually typed.  The length cap above is shared by
	# both forms: eight characters is eight seats spelled out, and the count part of
	# a glued token only ever has to reach that same 8.
	var at := _leading_digits(lower)
	return at > 0 and at < lower.length() and lower.substr(at).is_valid_identifier()


static func _leading_digits(word: String) -> int:
	## How many characters at the front of `word` are digits: the split point of a
	## glued seats token (`5rb` → 1), which both `_seats_slot` (what the slot means)
	## and `_is_profile_token` (which command the word belongs to) have to agree on.
	## Assumes `word` is already lower-cased.
	var n := 0
	while n < word.length() and word[n] >= "0" and word[n] <= "9":
		n += 1
	return n


static func _seats_slot(word: String) -> Dictionary:
	## What `sim`'s seats slot holds, as `{"bots": int, "pattern": String}`, the
	## pattern empty when the seats are left on the rotation:
	##   `3`     three seats on the deterministic rotation `_bot_for` gives them;
	##   `rbcr`  one seat per letter, so the count is the token's length;
	##   `5rb`   five seats on a pattern that CYCLES — seat *i* runs letter
	##           *i mod length*, so five seats are `rbrbr`, which is how a short
	##           pattern reaches a bigger table than it spells out.
	## An empty dict for a token that is none of these (`rbx`, `turbo`, ``), which
	## `_cmd_sim` refuses with its usage line; the seat count it returns is not
	## bounds-checked here, so `1rb` and `9rb` reach the command's own 2..8 guard.
	## Static because the splitter asks the same question about an open slot before
	## the command runs (see `_is_profile_token`).  The count goes *first*, which is
	## what keeps a trailing digit (`rb1`) a typo rather than a second spelling.
	var lower := word.to_lower()
	if lower.is_empty():
		return {}
	if _is_letters(lower):
		return {"bots": lower.length(), "pattern": lower}
	if lower.is_valid_int():
		return {"bots": lower.to_int(), "pattern": ""}
	var at := _leading_digits(lower)
	if at == 0:
		return {}  # no count in front of it: not the glued form
	var pattern := lower.substr(at)
	if not _is_letters(pattern):
		return {}  # digits then letters that name no profile
	return {"bots": lower.substr(0, at).to_int(), "pattern": pattern}


static func _within_volume(games: int, seats: int) -> bool:
	## Whether one batched command asks for at most `MAX_SEAT_GAMES` games' worth of
	## play — `sim`'s two per-slot bounds multiplied, which is what decides how long
	## the command runs.  Asked with the numbers rather than checked inside the loop,
	## so the boundary is a test: the largest batch the cap allows would cost about
	## a minute of CPU, which no test suite should spend.
	return games * seats <= MAX_SEAT_GAMES


static func _is_letters(word: String) -> bool:
	## Whether `word` is a profile letters token: at least one character, and every
	## character one of `PROFILE_LETTERS` (case-insensitive, like every other CLI
	## argument).  This is `sim`'s seats slot in the one-letter-per-seat form, and the
	## pattern part of its glued form (`_seats_slot`) — a single letter on its own also
	## names one profile wherever a profile is asked for (see `_profile_index`).  See
	## `PROFILE_LETTERS` for the mapping.
	var lower := word.to_lower()
	if lower.is_empty():
		return false
	for i in lower.length():
		if PROFILE_LETTERS.find(lower[i]) < 0:
			return false
	return true


static func _profile_letters(overrides: Dictionary, seats: int) -> String:
	## The letters form of a seat-to-profile table, in seat order: what each seat
	## actually plays, so `sim 3 7 rbcr` and `matchup`'s swapping sides export a
	## `profiles` field a reader can group results by.  A seat with no override is
	## on the deterministic rotation `_bot_for` gives it, which is why `sim`'s plain
	## integer seat counts still export a real composition ("rbc" for 3 seats)
	## rather than an empty field.  Static so `_run_sim_game` can build a row.
	var out := ""
	for i in range(seats):
		var prof := int(overrides.get(i, i % PROFILE_LETTERS.length()))
		out += PROFILE_LETTERS[prof]
	return out


func _require_turn() -> bool:
	if state == null:
		_fail("no game — use 'new 1 2' first")
		return false
	if state.phase != GameState.Phase.TURN:
		_fail("not your turn to draw (phase: %s)" % _phase_name())
		return false
	return true


func _print_turn_prompt() -> void:
	if state == null:
		return
	match state.phase:
		GameState.Phase.TURN:
			var p := state.players[state.current]
			_emit("  -> %s's turn (total %d, round %d, bust risk %.0f%%)" % [
				p.name, p.total_score, state.projected_score(state.current),
				state.bust_probability(state.current) * 100.0])
		GameState.Phase.ROUND_END:
			_emit("  Round %d over — 'next' to continue." % state.round_number)
		GameState.Phase.GAME_OVER:
			_emit("  Game over — %s wins with %d." % [
				state.players[state.winner].name, state.players[state.winner].total_score])
		_:
			pass


func _phase_name() -> String:
	return GameState.Phase.keys()[state.phase]


func _active_indices() -> String:
	var out := []
	for i in range(state.players.size()):
		var p := state.players[i]
		if p.active and not p.banked and not p.busted:
			out.append(str(i))
	return ", ".join(out)


func _seat_indices() -> String:
	## Every seat index, in play or not — `profile` names a seat for the rest of the
	## game, so a banked seat is still a valid answer (unlike an action target).
	var out := []
	for i in range(state.players.size()):
		out.append(str(i))
	return ", ".join(out)


static func _seat_index(players: Array, arg: String) -> int:
	## Resolve one seat argument to an index, the rule both seat-taking commands
	## use: an integer is the index, otherwise the whole argument is compared to the
	## seat names case-insensitively.  `arg` came from `split_words`, so a quoted
	## name (`"Bot 2"`) arrives as one word and can match a name with a space.
	## Returns -1 for a name no seat has and an out-of-range integer as given, so a
	## caller that needs to tell the two apart can bounds-check the result.
	if arg.is_valid_int():
		return arg.to_int()
	for i in range(players.size()):
		if players[i].name.to_lower() == arg.to_lower():
			return i
	return -1


static func _profile_index(word: String) -> int:
	## The `Bot.Profile` a word names, as its index in PROFILE_WORDS (which is in
	## that enum's declaration order, so the index *is* the value), or -1 when the
	## word is not a profile.  Case-insensitive, like every other CLI argument.
	## Both spellings of a profile are accepted on purpose: the word, and the single
	## letter `PROFILE_LETTERS` maps to the same enum value.  That makes the three
	## commands that name a profile symmetric — `sim`'s seats slot has taken letters
	## since PR #77, and `profile <seat> r` and `matchup r b 10` now read the same
	## way — and the choice is *not* extended to a letters token here: `rb` is a table
	## of two seats, not a profile, so it stays -1 and `matchup` refuses it.
	var lower := word.to_lower()
	var at := PROFILE_WORDS.find(lower)
	if at >= 0:
		return at
	# Exactly one character, because `String.find` is a *substring* search: without the
	# length guard `rbc` would read as the `r` at position 0.  A letters token of more
	# than one seat is `sim`'s seats slot, never a profile.
	if lower.length() != 1:
		return -1
	return PROFILE_LETTERS.find(lower)


static func _profile_arg(parts: Array, idx: int) -> int:
	## The profile in argument slot `idx`, or -1 when the slot is missing or holds
	## a word that names no profile.
	if parts.size() <= idx:
		return -1
	return _profile_index(String(parts[idx]))


static func _summary_line(kind: String, games: int, completed: int, seats: int,
		rounds_total: int, scores_total: int, table: String) -> String:
	## The head line of a batch report, shared by `sim` and `matchup` so the second
	## one cannot fork the first one's rounding (`%.1f` rounds, `%.0f` points) or
	## its guard against dividing by a run with nothing completed.  `table` is the
	## field naming what played — "`N` bots" for sim, "A=x vs B=y" for matchup.
	return "%s: %d games (%d completed), %s — avg %.1f rounds, avg %.0f pts/player" % [
		kind, games, completed, table,
		float(rounds_total) / float(maxi(1, completed)),
		float(scores_total) / float(maxi(1, completed * seats))]


func _int_arg(parts: Array, idx: int, fallback: int) -> int:
	if parts.size() > idx and parts[idx].is_valid_int():
		return parts[idx].to_int()
	return fallback


static func _seed_base(seed_val: int) -> int:
	## The base seed a batched run numbers its games from (`_cmd_sim`,
	## `_cmd_matchup`): the seed as given, or the wall clock when `0` was asked for.
	## `0` is resolved *here* rather than passed to `start_game`, where the engine
	## reads it as "reseed now" once per game, so a batch started inside the same
	## second collapsed onto one deal (fixed in `1f9bc26`).  A negative seed is not
	## resolved but refused by the callers, who own the usage message: game *i* is
	## seeded `base + i`, so a base below zero walks through `0` mid-batch and the
	## report prints a seed that does not replay it.
	return seed_val if seed_val != 0 else Time.get_unix_time_from_system()


static func _export_block(fmt: String, rows: Array, bots: int) -> PackedStringArray:
	## The machine-readable tail for a batched run (`sim` or `matchup`), as whole
	## lines ready to print: csv is a `seed,winner,rounds,score_0,…,profiles` header
	## then one row per game; jsonl is one compact JSON object per game, no header.
	## (A GUT test builds the same thing from `_sim_stats_row` output, so it needn't
	## drive the CLI loop.)
	var out := PackedStringArray()
	for row in rows:
		out.append(_stats_line_csv(row) if fmt == "csv" else _stats_line_jsonl(row))
	if fmt == "csv":
		out.insert(0, _csv_header(bots))
	return out


func _fail(msg: String) -> void:
	## Report a command error.  Emits the same prose as before and records the
	## message so the JSON line for this command reports ok=false + error, and
	## marks the session `failed` for the front end's exit status.
	_cmd_error = msg
	failed = true
	_emit(msg)


func _emit_json(line: String) -> void:
	## One machine-readable line for `line`, added after its human output.  It is
	## the last line the command produces, so an agent reads the tail of stdout.
	## `state` is null when no game has started (e.g. the command that just failed).
	var obj := {
		"cmd": line,
		"ok": _cmd_error == "",
		"error": null if _cmd_error == "" else _cmd_error,
		"state": CliReport.snapshot(state) if state != null else null,
	}
	_emit(JSON.stringify(obj))


## ---------------------------------------------------------------- Squall render
##
## Static, pure helper shared by the two Squall play sites: `_cmd_action` (the
## human `action` handler) and `_bot_action` (the auto/autoall bot turn).  Both
## call GameState.use_action_on and feed its `results` here, so every seat's
## forced draws — including the ' — discarded' marker PR #31 added — print byte-
## identical lines in the transcript.  Kept as a static seam (like the sim-export
## helpers above) so a GUT test can exercise it without a running CLI session.

static func _squall_draw_lines(results: Array, tname: String) -> Array[String]:
	## Render one Squall's forced draws (GameState.use_action_on's `results`, one
	## entry per draw actually made) as indented transcript lines: a bust, a
	## parachute save, an action card retired with no effect (' — discarded'), or a
	## plain card.  `tname` is the target's name (the parachute line names whom it
	## saved).  `dr["discarded_action"]` is always present on these entries (set in
	## use_action_on), so index it directly rather than defaulting it away.
	var lines: Array[String] = []
	for dr in results:
		var c: Card = dr["card"]
		if dr["busted"]:
			lines.append("  %s — BUST!" % c.display_name())
		elif dr["survived_parachute"]:
			lines.append("  %s — Parachute saves %s!" % [c.display_name(), tname])
		elif dr["discarded_action"]:
			lines.append("  %s — discarded" % c.display_name())
		else:
			lines.append("  %s" % c.display_name())
	return lines

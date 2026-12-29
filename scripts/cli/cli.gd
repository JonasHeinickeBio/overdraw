extends SceneTree
## Headless interactive CLI for Overdraw — the agent-playable interface.
##
## Usage:
##   ./overdraw                      # interactive REPL (terminal or pipe)
##   ./overdraw cmd <command>...     # one-shot: run the commands, then exit
##   printf "new 1 2 42\nhit\n..." | ./overdraw
##
## In one-shot mode the arguments after `cmd` are flattened and re-grouped by
## each command's arity, so `cmd "new 1 2 42" "status"` and `cmd new 1 2 42
## status` both work and an argument may itself be a command word (`action drop`).
##
## Command lines (both modes) are split quote-aware: a double-quoted span is one
## argument with the quotes removed, so a seat name containing a space is
## reachable — `action "Bot 2"`.  Unquoted, a name stays a single word.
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
  sim <games> <bots> [seed]    run N bot-only games, report results
  log [n]                      show last n log lines (default 15)
  json [on|off]                also print a machine-readable JSON line per command
  help                         this text
  quit | q | exit              leave
"""

## Every command word.  The one-shot splitter uses it to tell where one command
## ends and the next begins when the arguments were not quoted.
const COMMAND_WORDS := [
	"new", "status", "hit", "h", "stay", "s", "action", "drop", "next",
	"auto", "autoall", "sim", "log", "json", "help", "quit", "q", "exit",
]

## Argument slots each command has after its own word (a command that takes no
## argument is left out).  The one-shot splitter fills these before it lets the
## next command word start a new command, which is why `action drop` is one
## command — `drop` is the target — and not `action` followed by `drop`.
const ARG_MAX := {"new": 3, "sim": 3, "log": 1, "action": 1, "json": 1}

## Commands whose arguments are all integers.  A command word is never an
## integer, so for these a command word always begins the next command:
## `sim 3 hit` is `sim 3` and then `hit`.  `action` is absent on purpose: its
## argument is a seat name, and a name can be any word, `drop` included.
const NUMERIC_ARGS := ["new", "sim", "log"]

## Commands whose argument has to be one of a fixed set of words.  Without this
## `json` has one free-form slot and eats whatever follows it, so
## `cmd json status` would be a single `json status` command (which is not a
## setting) rather than the bare toggle followed by `status`.  Only `on`/`off`
## continue a `json` command.
const ARG_WORDS := {"json": ["on", "off"]}

## Commands that read or change the current game, so they print a JSON line when
## `json` mode is on.  `help`, `json`, `sim` and the quit words are meta or run
## their own games and stay human-prose only.
const JSON_COMMANDS := [
	"new", "status", "hit", "h", "stay", "s", "action", "drop", "next",
	"auto", "autoall", "log",
]

## Where to find the commands when stdin is a regular file (see _read_stdin).
const STDIN_PATH := "/dev/stdin"
## Helper used to drain stdin when it is a pipe instead of a file.
const CAT_PATH := "/bin/cat"

var state: GameState = null
var json_mode := false  ## when true, game commands also print one JSON line (see CliReport)
var _cmd_error := ""  ## error text for the command being handled ("" = no error)


func _initialize() -> void:
	print(BANNER)
	var args := OS.get_cmdline_user_args()
	if args.size() > 0 and args[0] == "cmd":
		for line in command_lines(PackedStringArray(args.slice(1))):
			if not _handle(line):
				break
		quit()
		return
	print("ready. type 'help'.  Commands are read as you pipe them in; typing by")
	print("hand needs Ctrl-D to end the session (Godot cannot read a terminal live).")
	var lines := _read_stdin()
	if lines.is_empty():
		push_error("no commands on stdin — pipe or redirect them, or use 'cmd' mode")
		quit()
		return
	for raw in lines:
		var line := raw.strip_edges()
		if line.is_empty() or line.begins_with("#"):
			continue
		print("> ", line)
		if not _handle(line):
			break
	quit()


func _read_stdin() -> PackedStringArray:
	## Commands read from stdin, as lines.
	##
	## Godot's FileAccess only opens regular files, so `./overdraw < cmds.txt`
	## can be read straight off /dev/stdin while `printf ... | ./overdraw` — a
	## pipe, the usual way to drive this — is refused with ERR_FILE_BAD_PATH.
	## Draining stdin through `cat`, which inherits our file descriptor, covers
	## the piped case (and a hand-typed session, once the user sends EOF).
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


func _handle(line: String) -> bool:
	## Returns false to quit the session.
	var parts := split_words(line)
	var cmd := parts[0].to_lower()
	_cmd_error = ""
	match cmd:
		"quit", "q", "exit":
			return false
		"help":
			print(HELP)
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
		"sim":
			_cmd_sim(parts)
		"log":
			_cmd_log(parts)
		_:
			print("unknown command '%s' — type 'help'" % cmd)
	if json_mode and JSON_COMMANDS.has(cmd):
		_emit_json(line)
	return true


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
	state = GameState.new()
	state.start_game(names, seed_val)
	print("Game started: %s" % ", ".join(names))
	_print_turn_prompt()


func _cmd_status() -> void:
	if state == null:
		_fail("no game — use 'new 1 2' first")
		return
	print("--- Round %d | phase: %s | deck: %d left ---" % [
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
		print("%s [%d] %-9s total=%-4d %-10s round=[%s]%s" % [
			marker, i, p.name, p.total_score, p.status_text(),
			", ".join(cards), (" (%s)" % ", ".join(extras)) if not extras.is_empty() else ""])
	if state.pending_action != null:
		print("PENDING ACTION: %s — choose target with 'action <n>' or 'drop'" %
			state.pending_action.display_name())
	if state.phase == GameState.Phase.GAME_OVER:
		print("*** %s WINS with %d! ***" % [state.players[state.winner].name,
			state.players[state.winner].total_score])


func _cmd_hit() -> void:
	if not _require_turn():
		return
	# hit() hands the turn over, so remember who drew before printing about it.
	var actor := state.players[state.current]
	var r := state.hit()
	var c: Card = r["card"]
	if c == null:
		print("%s: the deck is exhausted — no card to draw." % actor.name)
	elif r["busted"]:
		print("%s drew %s — BUST! Round lost." % [actor.name, c.display_name()])
	elif r["survived_parachute"]:
		print("%s drew %s — Parachute saved them!" % [actor.name, c.display_name()])
	elif r["pending"]:
		print("%s drew %s — choose a target with 'action <n>' or 'drop'" % [
			actor.name, c.display_name()])
	else:
		var msg := "%s drew %s" % [actor.name, c.display_name()]
		if r["overdraw"]:
			msg += " — OVERDRAW! (+%d)" % Card.OVERDRAW_BONUS
		print(msg)
	_print_turn_prompt()


func _cmd_stay() -> void:
	if not _require_turn():
		return
	var p := state.players[state.current]
	state.stay()
	print("%s banks %d." % [p.name, p.round_score()])
	_print_turn_prompt()


func _cmd_action(parts: Array) -> void:
	if state == null or state.phase != GameState.Phase.ACTION_PENDING:
		_fail("no pending action")
		return
	var target := -1
	var auto_selected := false
	if parts.size() > 1:
		if parts[1].is_valid_int():
			target = parts[1].to_int()
		else:
			# `parts` came from split_words, so a quoted name (`"Bot 2"`) arrives
			# as one part and can match a seat name that contains a space.
			for i in range(state.players.size()):
				if state.players[i].name.to_lower() == parts[1].to_lower():
					target = i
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
		print("(auto-target: %s — highest projected score)" % t.name)
	var r := state.use_action_on(target)
	var card: Card = r["card"]
	var tname: String = state.players[r["target"]].name
	if card.kind == Card.Kind.ANCHOR:
		print("Anchor! %s is forced to bank." % tname)
	else:
		print("Squall! %s must draw 3:" % tname)
		for dr in r["results"]:
			var c: Card = dr["card"]
			if dr["busted"]:
				print("  %s — BUST!" % c.display_name())
			elif dr["survived_parachute"]:
				print("  %s — Parachute saves %s!" % [c.display_name(), tname])
			else:
				print("  %s" % c.display_name())
	_print_turn_prompt()


func _cmd_drop() -> void:
	if state == null or state.phase != GameState.Phase.ACTION_PENDING:
		_fail("no pending action")
		return
	state.discard_action()
	print("Action dropped.")
	_print_turn_prompt()


func _cmd_next() -> void:
	if state == null:
		_fail("no game")
		return
	if state.phase != GameState.Phase.ROUND_END:
		_fail("round is not over (phase: %s)" % _phase_name())
		return
	state.next_round()
	print("--- Round %d begins ---" % state.round_number)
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
					print("--- Round %d begins ---" % state.round_number)
				else:
					print("Round %d over — type 'next' for the next round." % state.round_number)
					_cmd_status()
					return
			GameState.Phase.GAME_OVER:
				print("*** %s WINS with %d! ***" % [state.players[state.winner].name,
					state.players[state.winner].total_score])
				return
			_:
				return
	print("auto: iteration limit reached")


func _bot_turn() -> void:
	var idx := state.current
	var bot := _bot_for(idx)
	if bot.decide_hit(state, idx):
		var r := state.hit()
		var c: Card = r["card"]
		if c == null:
			print("[bot] %s finds the deck exhausted" % state.players[idx].name)
		elif r["busted"]:
			print("[bot] %s drew %s — BUST!" % [state.players[idx].name, c.display_name()])
		else:
			print("[bot] %s drew %s" % [state.players[idx].name, c.display_name()])
	else:
		var p := state.players[idx]
		state.stay()
		print("[bot] %s stays with %d" % [p.name, p.round_score()])


func _bot_action() -> void:
	var card: Card = state.pending_action
	var target := Bot.choose_action_target(state, state.current)
	if target < 0:
		state.discard_action()
		print("[bot] %s drops the %s" % [state.players[state.current].name, card.display_name()])
		return
	state.use_action_on(target)
	print("[bot] %s plays %s on %s" % [state.players[state.current].name,
		card.display_name(), state.players[target].name])


func _bot_for(idx: int) -> Bot:
	## Deterministic profile per seat: rotates reckless/balanced/cautious.
	var profiles := [Bot.Profile.RECKLESS, Bot.Profile.BALANCED, Bot.Profile.CAUTIOUS]
	return Bot.from_profile(profiles[idx % profiles.size()])


func _cmd_sim(parts: Array) -> void:
	var games := _int_arg(parts, 1, 10)
	var bots := _int_arg(parts, 2, 3)
	var seed_val := _int_arg(parts, 3, 0)
	if games < 1 or games > 10000 or bots < 2 or bots > 8:
		print("usage: sim <games 1-10000> <bots 2-8> [seed]")
		return
	# Seed every game off a single base so the N games in one run are all
	# different.  Passing `0` straight to start_game (the old behaviour) made the
	# engine reseed from the wall clock once per game, so all games started inside
	# the same second shared one seed and produced identical results (e.g. 20-0-0).
	# A non-zero `seed` stays reproducible; `0` stays non-deterministic per run.
	var base: int = seed_val if seed_val != 0 else Time.get_unix_time_from_system()
	var wins := {}
	var completed := 0  ## games that actually reached GAME_OVER
	var rounds_total := 0
	var scores_total := 0
	for g in range(games):
		var names: Array[String] = []
		for i in range(bots):
			names.append("Bot %d" % (i + 1))  # same 1-based names as `new`
		var s := GameState.new()
		s.start_game(names, base + g)
		var guard := 0
		while s.phase != GameState.Phase.GAME_OVER and guard < 100000:
			guard += 1
			match s.phase:
				GameState.Phase.TURN:
					if _bot_for(s.current).decide_hit(s, s.current):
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
					s.next_round()
				_:
					break
		if s.phase == GameState.Phase.GAME_OVER:
			completed += 1
			wins[s.winner] = wins.get(s.winner, 0) + 1
			rounds_total += s.round_number
			for p in s.players:
				scores_total += p.total_score
	print("sim: %d games (%d completed), %d bots — avg %.1f rounds, avg %.0f pts/player" % [
		games, completed, bots,
		float(rounds_total) / float(maxi(1, completed)),
		float(scores_total) / float(maxi(1, completed * bots))])
	for i in range(bots):
		print("  Bot %d: %d wins" % [i + 1, wins.get(i, 0)])


func _cmd_log(parts: Array) -> void:
	if state == null:
		_fail("no game")
		return
	var n := _int_arg(parts, 1, 15)
	var start := maxi(0, state.log.size() - n)
	for i in range(start, state.log.size()):
		print("  ", state.log[i])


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
				print("usage: json [on|off]")
				return
	else:
		json_mode = not json_mode
	print("JSON output: %s" % ("on" if json_mode else "off"))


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
	for word in words:
		if current.is_empty() or not _is_argument(word, slots, numeric, picks):
			if not current.is_empty():
				lines.append(_join_words(current))
			current = PackedStringArray([word])
			var lower := word.to_lower()
			if COMMAND_WORDS.has(lower):
				slots = int(ARG_MAX.get(lower, 0))
				numeric = NUMERIC_ARGS.has(lower)
				picks = ARG_WORDS.get(lower, [])
			else:
				slots = -1  # unknown command: take its words as they come
				numeric = false
				picks = []
			continue
		current.append(word)
		if slots > 0:
			slots -= 1
	if not current.is_empty():
		lines.append(_join_words(current))
	return lines


static func _is_argument(word: String, slots: int, numeric: bool,
		picks: Array) -> bool:
	## Whether `word` continues the command being assembled instead of starting
	## a new one.  `slots` < 0 marks an unknown command, which takes anything up
	## to the next command word; `slots` == 0 means the command is complete;
	## `numeric` and `picks` narrow what an open slot accepts.
	if slots < 0:
		return not COMMAND_WORDS.has(word.to_lower())
	if slots == 0:
		return false
	if numeric:
		return word.is_valid_int()
	if not picks.is_empty():
		return picks.has(word.to_lower())
	return true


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
			print("  -> %s's turn (total %d, round %d, bust risk %.0f%%)" % [
				p.name, p.total_score, state.projected_score(state.current),
				state.bust_probability(state.current) * 100.0])
		GameState.Phase.ROUND_END:
			print("  Round %d over — 'next' to continue." % state.round_number)
		GameState.Phase.GAME_OVER:
			print("  Game over — %s wins with %d." % [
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


func _int_arg(parts: Array, idx: int, fallback: int) -> int:
	if parts.size() > idx and parts[idx].is_valid_int():
		return parts[idx].to_int()
	return fallback


func _fail(msg: String) -> void:
	## Report a command error.  Prints the same prose as before and records the
	## message so the JSON line for this command reports ok=false + error.
	_cmd_error = msg
	print(msg)


func _emit_json(line: String) -> void:
	## One machine-readable line for `line`, printed after its human output.  It is
	## the last line the command produces, so an agent reads the tail of stdout.
	## `state` is null when no game has started (e.g. the command that just failed).
	var obj := {
		"cmd": line,
		"ok": _cmd_error == "",
		"error": null if _cmd_error == "" else _cmd_error,
		"state": CliReport.snapshot(state) if state != null else null,
	}
	print(JSON.stringify(obj))


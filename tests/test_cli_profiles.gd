extends GutTest
## Tests for the two per-seat bot-profile commands: `profile <seat> <profile>` and
## `matchup <profileA> <profileB> [--runs] <games> [seed] [csv|jsonl]`, plus the
## profile-slot of `sim <games> <bots|rbc> [seed] [csv|jsonl]`.
##
## `profile` is the interactive half of the same feature `matchup` measures: the
## engine already had profiles (`Bot.from_profile`, `bot.gd:27-30`), but the CLI
## only ever used the deterministic seat rotation, so an agent could not ask "what
## does seat 2 play like" or "who wins, reckless or cautious" without a source
## change.  Both commands therefore get exercised through `CliSession.run_line`
## (the whole point of that class is that a GUT script can drive a session with no
## engine loop — see test_cli_session.gd), and the decision probe below stacks the
## deck so a bot's HIT/STAY choice is a known consequence of the profile rather
## than an artifact of a shuffle.
##
## The last two tests are byte-identity locks on `sim`'s and `new`/`status`'s
## output.  This PR routes the sim summary through a new shared `_summary_line`
## helper and inserts a reset inside `_cmd_new`, both of which sit on the path that
## produces those transcripts, and the README publishes them as the contract
## ("the *shape* is the contract").  The expected blocks below were recorded from
## the pre-change CLI at main, so they are a regression lock, not a restatement of
## what the code does now.
##
## Every test uses a FIXED, positive seed (0 means "take the clock", a negative base
## is refused because the run counts up through it — see
## `test_a_seed_that_would_cross_zero_is_refused`), and the matchup runs are 2-4
## games: the report itself is what is asserted, not the balance of the profiles, so
## a small n is both enough and cheap.  One test plays 201 games, because proving the
## `--runs` ceiling means playing past the old one; it costs about two seconds.

const Session := preload("res://scripts/cli/cli_session.gd")

const SEED := 42
const USAGE := "usage: matchup <profileA> <profileB> <games 1-200> [seed 0 or positive]"
const SIM_USAGE := "usage: sim <games 1-10000> <bots 2-8> [seed 0 or positive]"


# ---------------------------------------------------------------- helpers

func _table() -> CliSession:
	## `new 1 3`: seat 0 is the human, seats 1-3 are bots.  Seat 1's profile from
	## the rotation is `balanced` (index 1 % 3), which is the seat the probes below
	## move out of that band.
	var s := Session.new()
	s.run_line("new 1 3 %d" % SEED)
	return s


func _fresh(state: GameState, idx: int) -> PlayerState:
	## Put a seat into a known EMPTY round state (its opening card is random
	## otherwise).  Same pattern as test_cli_discard_marker.gd.
	var p: PlayerState = state.players[idx]
	p.round_cards.clear()
	p.parachute_held = false
	p.overdraw = false
	p.busted = false
	p.banked = false
	p.active = true
	return p


func _give(state: GameState, idx: int, cards: Array) -> PlayerState:
	## Put a seat into a known round state holding exactly `cards`.
	var p := _fresh(state, idx)
	for c in cards:
		p.round_cards.append(c)
	return p


func _stack(state: GameState, cards: Array) -> void:
	## Replace the deck with `cards` in DRAW ORDER.  `Deck.draw()` is `pop_back()`,
	## so the LAST element appended is drawn first: append in reverse.
	state.deck._cards.clear()
	for i in range(cards.size() - 1, -1, -1):
		state.deck._cards.append(cards[i])


func _stack_the_reckless_band(s: CliSession) -> void:
	## Seat 1 holds [5, 8] (stake 13) and the deck is ten number cards: four of
	## them duplicate what the seat holds (p = 4/10 = 0.4) and six are safe and
	## average 7.0 (g = 42/6 = 7.0), so
	##     EV = (1 - p) * g - p * s = 0.6 * 7.0 - 0.4 * 13 = -1.0
	## which is inside the band only RECKLESS plays in (threshold -2.0): BALANCED
	## (0.0) and CAUTIOUS (3.0) both stay.  The first card in draw order is a safe
	## 2, so a HIT shows up in the transcript as a draw rather than a bust.  Seat 1
	## is put on the clock because round 1 starts at seat 0, the human.
	var state := s.state
	_give(state, 1, [Card.number(5), Card.number(8)])
	state.current = 1
	_stack(state, [Card.number(2), Card.number(5), Card.number(8), Card.number(5),
		Card.number(8), Card.number(10), Card.number(10), Card.number(6),
		Card.number(7), Card.number(7)])


func _int_after(report: String, prefix: String) -> int:
	## The first integer on the report line beginning with `prefix`, or -1 when no
	## line does.  Reading the numbers back out of the printed report is what makes
	## these tests check the contract an agent parses, not a private field.
	for line in report.split("\n"):
		if line.begins_with(prefix):
			for word in line.split(" ", false):
				if word.is_valid_int():
					return word.to_int()
	return -1


# ---------------------------------------------------------------- profile

func test_a_profile_override_changes_the_next_decision_for_that_seat() -> void:
	## The core contract: setting a seat to RECKLESS makes it take a draw its
	## rotation profile (BALANCED) refuses, on the same stacked deck.  Proved as a
	## pair, so the assertion cannot pass by the setup being degenerate.
	var stays := _table()
	_stack_the_reckless_band(stays)
	var before := stays.run_line("auto").split("\n")[0]
	assert_eq(before, "[bot] Bot 1 stays with 13",
			"unoverridden, seat 1 is BALANCED and refuses an EV of -1.0: %s" % before)

	var hits := _table()
	_stack_the_reckless_band(hits)
	var note := hits.run_line("profile 1 reckless")
	assert_true(note.contains("Seat 1 (Bot 1) will play reckless (was balanced)"),
			"the command names the seat, the new profile and what it replaces: %s" % note)
	assert_eq(hits.run_line("auto").split("\n")[0], "[bot] Bot 1 drew 2",
			"from its next decision the seat plays RECKLESS and takes the draw")


func test_a_cautious_override_makes_a_seat_refuse_what_it_would_draw() -> void:
	## The other direction, so the override is not just "always hit".  Seat 1 holds
	## [4] (stake 4) over an eight-card deck with one duplicate of it (p = 0.125)
	## and seven safe cards averaging 20/7 (g = 2.857), so
	##     EV = 0.875 * 2.857 - 0.125 * 4 = 2.0
	## which sits in the band BALANCED plays in (0.0) and CAUTIOUS (3.0) refuses:
	## the same stacked deal answers "drew 5" before the override and "stays with 4"
	## after it.
	var s := _table()
	_give(s.state, 1, [Card.number(4)])
	s.state.current = 1
	_stack(s.state, [Card.number(5), Card.number(4), Card.number(1), Card.number(1),
		Card.number(2), Card.number(3), Card.number(3), Card.number(5)])
	assert_eq(s.run_line("auto").split("\n")[0], "[bot] Bot 1 drew 5",
			"EV 2.0 is above the BALANCED threshold, so the seat draws")
	var t := _table()
	_give(t.state, 1, [Card.number(4)])
	t.state.current = 1
	_stack(t.state, [Card.number(5), Card.number(4), Card.number(1), Card.number(1),
		Card.number(2), Card.number(3), Card.number(3), Card.number(5)])
	t.run_line("profile 1 cautious")
	assert_eq(t.run_line("auto").split("\n")[0], "[bot] Bot 1 stays with 4",
			"the same seat under CAUTIOUS banks the same row instead of drawing")


func test_profile_rejects_a_human_seat_a_bad_index_and_a_bad_profile() -> void:
	## Three failures, each with its own message and none of them storing anything.
	var s := _table()
	assert_true(s.run_line("profile 0 cautious").contains("is a human (Human 1)"),
			"a human seat is refused by name, not silently handed to a bot")
	assert_true(s.run_line("profile 9 cautious").contains("bad seat"),
			"an index off the end is a seat error")
	assert_true(s.run_line("profile 1 turbo").contains("bad profile"),
			"a word that names no profile is a profile error")
	assert_eq(s._profile_overrides.size(), 0, "and none of that was stored")


func test_profile_needs_a_game_and_both_arguments() -> void:
	var bare := Session.new().run_line("profile 1 cautious")
	assert_true(bare.contains("no game — use 'new 1 2' first"),
			"no game is the same prose every other game command uses: %s" % bare)
	var short := _table().run_line("profile 1")
	assert_eq(short, "usage: profile <seat> <reckless|balanced|cautious>",
			"a missing profile slot is a usage error: %s" % short)


func test_profile_takes_a_quoted_seat_name_like_action_does() -> void:
	## The seat argument is resolved by `_seat_index`, the same index-or-exact-name
	## rule `action` uses (RULES.md §10), so a two-word name needs quoting here too.
	var s := _table()
	assert_true(s.run_line('profile "bot 2" cautious').contains("Seat 2 (Bot 2)"),
			"the name is matched case-insensitively and quoted as one word")
	assert_eq(s._profile_overrides.get(2, -1), Bot.Profile.CAUTIOUS,
			"and it lands on the seat the name named")


func test_new_starts_a_clean_profile_sheet() -> void:
	## Overrides belong to a game instance, not to the process: `new` clears them,
	## so a seat is back on the rotation and the note says so.
	var s := _table()
	s.run_line("profile 1 cautious")
	assert_eq(s._profile_overrides.size(), 1, "the override is live for this game")
	s.run_line("new 1 3 999")
	assert_eq(s._profile_overrides.size(), 0, "a new game starts from the rotation")
	assert_true(s.run_line("profile 1 reckless").contains("(was balanced)"),
			"seat 1 is back on its rotation profile, not on the old override")


# ---------------------------------------------------------------- matchup

func test_matchup_accounts_for_every_game_it_ran() -> void:
	## Wins per side plus the unfinished count have to add up to `games`: no win may
	## be lost to the seat-swap bookkeeping.
	var report := Session.new().run_line("matchup reckless cautious 3 %d" % SEED)
	var a := _int_after(report, "  A (")
	var b := _int_after(report, "  B (")
	var left := _int_after(report, "  drawn/unfinished:")
	assert_true(a >= 0 and b >= 0 and left >= 0, "all three counts printed: %s" % report)
	assert_eq(a + b + left, 3, "A %d + B %d + unfinished %d is the 3 games played" % [a, b, left])
	assert_eq(left, 0, "a two-bot game always finishes; the guard is not being hit")


func test_matchup_names_the_sides_by_input_order_not_by_seat() -> void:
	## A is the first profile typed, B the second, whatever seat each ends up in —
	## which is the whole reason the report is per-side and not per-seat.
	var first := Session.new().run_line("matchup reckless cautious 2 %d" % SEED)
	var flipped := Session.new().run_line("matchup cautious reckless 2 %d" % SEED)
	assert_true(first.contains("A=reckless vs B=cautious"), "header names A first: %s" % first)
	assert_true(first.split("\n")[1].begins_with("  A (reckless):"), "the A line names A's profile")
	assert_true(flipped.contains("A=cautious vs B=reckless"),
			"typing them the other way round swaps the labels, not the seats")


func test_matchup_is_the_same_bytes_twice() -> void:
	## Determinism: same seed, same games, byte-for-byte, across two sessions.  The
	## averages are rounded, the seed base is printed, and nothing reads the clock
	## while a fixed seed is in hand.
	var a := Session.new().run_line("matchup balanced reckless 3 4242")
	var b := Session.new().run_line("matchup balanced reckless 3 4242")
	assert_ne(a, "", "the report is not empty")
	assert_eq(a, b, "two runs of the same seeded matchup are byte-identical")


func test_matchup_hands_the_dealer_seat_over_every_other_game() -> void:
	## The seat swap, twice: as printed (odd `games` leaves A one up on it, which is
	## why the split is reported) and as the rule the loop actually applies.
	var report := Session.new().run_line("matchup reckless cautious 3 %d" % SEED)
	assert_true(report.contains("seat swap: A dealt 2 games, B dealt 1"),
			"3 games means A deals the odd ones: %s" % report)
	var even := Session.new().run_line("matchup reckless cautious 4 %d" % SEED)
	assert_true(even.contains("seat swap: A dealt 2 games, B dealt 2"),
			"an even run splits the dealer seat down the middle: %s" % even)
	# The parity rule itself, with no games played: 0 = RECKLESS, 2 = CAUTIOUS.
	var first: Dictionary = Session._matchup_overrides(0, 2, 0)
	assert_eq([int(first[0]), int(first[1])], [0, 2], "game 0: A in the dealer seat")
	var second: Dictionary = Session._matchup_overrides(0, 2, 1)
	assert_eq([int(second[0]), int(second[1])], [2, 0], "game 1: the sides are swapped")


func test_matchup_guards_its_bounds_like_sim_guards_its_own() -> void:
	## 1..200 games, and a slot that is not a profile is a usage error too.  Each
	## line gets its own session, because a `_fail` marks the session failed.  A
	## count above 200 is not in this list: it gets the same line *plus* the name of
	## the flag that raises the ceiling, so it is `test_the_games_ceiling...`.
	for line in ["matchup reckless cautious 0 42", "matchup reckless cautious",
			"matchup turbo cautious 3 42", "matchup reckless 3 42",
			"matchup reckless cautious --runs", "matchup reckless cautious --runs x",
			"matchup reckless cautious 3 42 turbo"]:
		var s := Session.new()
		assert_eq(s.run_line(line), USAGE, "'%s' is refused with the usage line" % line)
		assert_true(s.failed, "'%s' counts as a failed command" % line)
	# `--runs` takes the flag's own ceiling, and says so rather than repeating a
	# range the reader has already gone past.
	var over := Session.new().run_line("matchup reckless cautious --runs 2001 42")
	assert_true(over.contains("2000"), "the flag's own limit is printed: %s" % over)
	assert_true(over.begins_with(USAGE), "and it is still the usage line first: %s" % over)


func test_the_games_ceiling_is_raised_by_runs_not_by_a_bigger_number() -> void:
	## The whole point of `--runs` is a longer measurement in one command: 600 games
	## of one pair used to be three reports a reader had to add up by hand.  The
	## positional count keeps its guard, and is refused by naming the flag.
	var plain := Session.new().run_line("matchup reckless cautious 201 42")
	assert_true(plain.begins_with(USAGE), "over the ceiling is still the usage line: %s" % plain)
	assert_true(plain.contains("--runs"), "and it names the way to ask for it: %s" % plain)
	assert_false(plain.contains("games ("), "no report for a refused count: %s" % plain)
	# 201 games is the cheapest number that could not be typed before the flag, and
	# it is real: the guard is what a 2000-game analysis pass runs into.
	var raised := Session.new().run_line("matchup reckless cautious --runs 201 42")
	assert_true(raised.begins_with("matchup: 201 games"),
			"with --runs the same count plays: %s" % raised.left(60))
	assert_true(raised.contains("  seed: 42"), "off the seed it prints back")


func test_a_seed_that_would_cross_zero_is_refused() -> void:
	## Regression from PR #70's review: `matchup reckless cautious 2 -1` used to run,
	## seed its second game with `-1 + 1 == 0`, and `start_game` reads a seed of 0 as
	## "reseed from the clock" (`game_state.gd:60`) — so the report printed `seed: -1`
	## while nothing typed `-1` replays it.  A base below zero is therefore refused,
	## in both batched commands, and `0` itself keeps meaning "random" (`_seed_base`).
	for line in ["matchup reckless cautious 2 -1", "matchup balanced cautious 4 -100",
			"sim 3 2 -1", "sim 100 4 -9"]:
		var s := Session.new()
		var out := String(s.run_line(line))
		assert_true(s.failed, "'%s' is refused, not played" % line)
		assert_true(out.contains("seed"), "'%s' names the slot: %s" % [line, out])
		assert_false(out.contains("games ("), "no report for '%s': %s" % [line, out])
	# A positive base still plays, and the printed seed is the one to type again.
	var played := Session.new().run_line("matchup reckless cautious 2 21")
	assert_true(played.begins_with("matchup: 2 games"), "a positive seed plays: %s" % played)
	assert_true(played.contains("  seed: 21"), "the base prints back as typed: %s" % played)
	# `0` is not refused: it is the random path, resolved to a base of its own.
	var random := Session.new().run_line("sim 2 2 0")
	assert_true(random.begins_with("sim: 2 games"), "seed 0 still runs: %s" % random)


func test_matchup_leaves_the_game_on_the_table_alone() -> void:
	## Like `sim`, matchup runs its own games: it must not touch `state`, or an
	## agent could not ask for a head-to-head in the middle of a session.
	var s := _table()
	var before := s.run_line("status")
	s.run_line("matchup reckless cautious 2 42")
	assert_eq(s.run_line("status"), before, "the session's own game is exactly as it was")


# ---------------------------------------------------------------- byte identity

func test_sim_summary_bytes_are_unchanged() -> void:
	## Recorded from the pre-change CLI (`./overdraw cmd sim 12 3 7` at main), and
	## the shape the README's example session publishes.  `_cmd_sim` now builds this
	## line through `_summary_line`, so this is the lock that says the refactor cost
	## nothing.
	var expected := [
		"sim: 12 games (12 completed), 3 bots — avg 8.7 rounds, avg 168 pts/player",
		"  Bot 1: 3 wins",
		"  Bot 2: 1 wins",
		"  Bot 3: 8 wins",
	]
	assert_eq(Session.new().run_line("sim 12 3 7"), "\n".join(expected))


func test_new_and_status_bytes_are_unchanged() -> void:
	## Same lock for `new` (whose body this PR edits to reset the overrides) plus
	## `status`, on the seed the README's example session uses.
	var expected := [
		"Game started: Human 1, Bot 1, Bot 2",
		"  -> Human 1's turn (total 0, round 10, bust risk 9%)",
		"--- Round 1 | phase: TURN | deck: 91 left ---",
		">> [0] Human 1   total=0    in play    round=[10]",
		"   [1] Bot 1     total=0    in play    round=[10]",
		"   [2] Bot 2     total=0    in play    round=[6]",
	]
	var s := Session.new()
	assert_eq("%s\n%s" % [s.run_line("new 1 2 42"), s.run_line("status")],
			"\n".join(expected))


# ---------------------------------------------------------------- matchup export tail

func test_matchup_prints_the_same_per_game_tail_as_sim() -> void:
	## The rows are `_export_block`'s shape, so a head-to-head of any length can be
	## plotted instead of read off the five summary lines: a csv header plus one row
	## per game, or one jsonl object each, always *after* the human report.  The
	## `profiles` column is what makes the seat swap readable — the sides change seat
	## every game, so a winner index alone cannot say who won.
	var csv := String(Session.new().run_line("matchup reckless cautious 2 42 csv")).split("\n")
	assert_true(csv[0].begins_with("matchup: 2 games"), "the report is still the head: %s" % csv[0])
	assert_eq(String(csv[csv.size() - 3]),
			"seed,winner,rounds,score_0,score_1,profiles", "the documented header, after the report")
	# The two data rows, checked field by field (scores and winner are the engine's):
	var tail := csv.slice(csv.size() - 2)
	assert_eq(tail.size(), 2, "one row per game")
	for i in range(2):
		var cols: PackedStringArray = String(tail[i]).split(",")
		assert_eq(cols.size(), 6, "seed,winner,rounds + 2 scores + profiles")
		assert_eq(cols[0], str(42 + i), "the row carries its own seed")
		assert_true(cols[1].is_valid_int() and cols[1].to_int() >= 0,
				"a seat index won: %s" % tail[i])
		assert_eq(cols[5], "rc" if i == 0 else "cr",
				"game %d has %s in the dealer seat" % [i, "A" if i == 0 else "B"])
	var jsonl := String(Session.new().run_line("matchup balanced reckless 2 42 jsonl")).split("\n")
	var row: Dictionary = JSON.parse_string(String(jsonl[jsonl.size() - 2]))
	assert_eq(int(row["seed"]), 42, "jsonl is one object per game, no header")
	assert_eq(row["profiles"], "br", "the same field, named by profile letters")
	assert_eq((row["scores"] as Array).size(), 2, "two seats, two scores")


# ---------------------------------------------------------------- sim profile-slot

func test_a_profile_slot_names_the_seats_and_stays_reproducible() -> void:
	## `sim 12 rbc 7` asks for the rotation by name, so it has to play exactly the
	## table `sim 12 3 7` plays — that identity is the byte-identity proof for the
	## integer form, and the win counts are the whole game reduced.  `rrbc` is a
	## four-seat table no seat count can ask for, and both the report and every
	## export row say what actually ran.
	var named := String(Session.new().run_line("sim 12 rbc 7")).split("\n")
	var rotated := String(Session.new().run_line("sim 12 3 7")).split("\n")
	assert_eq(named.slice(1), rotated.slice(1),
			"naming the rotation changes the label, not the game")
	assert_true(String(rotated[0]).contains(", 3 bots —"),
			"the integer form is labelled exactly as before: %s" % rotated[0])
	assert_true(String(named[0]).contains(", 3 bots (rbc) —"),
			"the letters form names its seats: %s" % named[0])
	var mixed := String(Session.new().run_line("sim 4 rrbc 7 jsonl")).split("\n")
	var row: Dictionary = JSON.parse_string(String(mixed[mixed.size() - 1]))
	assert_eq(row["profiles"], "rrbc", "each row records who ran each seat")
	assert_eq((row["scores"] as Array).size(), 4, "four letters, four seats")
	assert_true(String(mixed[0]).contains(", 4 bots (rrbc)"),
			"and the report does too: %s" % mixed[0])


func test_a_profile_slot_that_names_nothing_is_one_clean_error() -> void:
	## Neither a seat count nor a letters token: one usage line that shows both
	## accepted forms, and no game played behind it.  The alternative — the old
	## silent fallback to three seats — reports a table nobody asked for, and letting
	## the splitter break the line instead reports a bogus *command* after a full
	## game, which is two answers to one command.
	for line in ["sim 3 rbx 7", "sim 3 turbo", "sim 3 rb1 7"]:
		var s := Session.new()
		var out := String(s.run_line(line))
		assert_true(s.failed, "'%s' fails the command" % line)
		assert_eq(out.split("\n").size(), 1, "'%s' is one error line: %s" % [line, out])
		assert_true(out.contains("rbcr"), "'%s' shows the letters form: %s" % [line, out])
		assert_false(out.contains("games ("), "no report behind the error: %s" % out)
	# One letter is one seat, and the engine seats run from two: the count guard
	# answers that, in the same line the integer form uses.
	var alone := Session.new()
	assert_eq(alone.run_line("sim 3 r 7"), SIM_USAGE, "one seat is below the minimum")
	assert_true(alone.failed, "and it is a failure")


func test_a_profile_batch_is_reproducible_and_its_export_too() -> void:
	## The determinism contract the export exists for, now for a mixed table: the same
	## seed and the same seat composition give the same bytes, twice, in two fresh
	## sessions, and a different composition gives different ones.
	var a := Session.new().run_line("sim 5 rbcr 4242 csv")
	var b := Session.new().run_line("sim 5 rbcr 4242 csv")
	assert_eq(a, b, "the same letters batch replays byte for byte")
	assert_ne(a, Session.new().run_line("sim 5 cbrb 4242 csv"),
			"a different table is a different run")

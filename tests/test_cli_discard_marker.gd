extends GutTest
## Tests that every seat's Squall prints the ' — discarded' marker identically.
##
## PR #31 added the marker to the human `action` handler's squall loop only, so a
## bot-driven Squall (the `auto`/`autoall` path, cli_session.gd `_bot_action`) still
## printed the bare card name — an agent parsing the transcript could not tell a
## discarded action from a card that landed on the row.  Both handlers now render
## their forced draws through one shared static helper, cli_session.gd
## `_squall_draw_lines(results, target_name)`, which is a pure function of the
## `results` array GameState.use_action_on returns.  These tests drive the REAL
## engine to produce that array (deck-stacked, fixed non-zero seed) and pin the
## helper's output, so the marker contract is checked at the one seam both paths
## share rather than by capturing the CLI SceneTree loop (which cannot be driven
## from a GUT test, see test_cli_json.gd's header).
##
## Every test uses a FIXED, non-zero seed (seed 0 means "time-based" in
## start_game, which would make the run non-reproducible) and stacks the deck via
## _stack() so the forced draws are known rather than shuffled in.

const Session := preload("res://scripts/cli/cli_session.gd")

const DISCARD_MARK := " — discarded"  # em dash + 'discarded', the PR #31 contract


# ---------------------------------------------------------------- helpers

func _game(player_count: int, seed_val: int) -> GameState:
	## A started game with deterministic seats named P1..Pn.
	var names: Array[String] = []
	for i in range(player_count):
		names.append("P%d" % (i + 1))
	var state := GameState.new()
	state.start_game(names, seed_val)
	return state


func _stack(state: GameState, cards: Array) -> void:
	## Replaces the deck with `cards` (an Array of Card) in DRAW ORDER. Deck.draw()
	## is pop_back(), so the LAST appended element is drawn first: append in
	## reverse. `_cards` is only private by naming convention (same as test_game_state).
	state.deck._cards.clear()
	for i in range(cards.size() - 1, -1, -1):
		state.deck._cards.append(cards[i])


func _fresh(state: GameState, idx: int) -> PlayerState:
	## Put a seat into a known EMPTY round state (opening card is random otherwise).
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


func _bot_squall_flipping_an_anchor() -> Dictionary:
	## Drive a bot turn: the actor draws a Squall and plays it, via the exact
	## choose_action_target() + use_action_on() sequence cli_session.gd `_bot_action` runs,
	## onto a victim whose first forced draw turns up an Anchor.  Returns the
	## `use_action_on` result plus the victim name so the test can render it.
	var state := _game(3, 96)
	var actor := state.current
	var seats := [0, 1, 2]
	seats.erase(actor)
	var victim: int = seats[0]  # the seat we force the Squall onto
	var other: int = seats[1]   # the third seat, taken out of the bot's options
	# Give the actor a safe row so hit() draws from the stacked deck cleanly.
	_give(state, actor, [Card.number(4)])
	_fresh(state, victim)  # empty row, still in play, so the forced draws land here
	# Retire the third seat so the bot's "highest projected score" heuristic can
	# only pick `victim` — the target decision becomes deterministic.
	state.players[other].banked = true
	# Draw order for the actor then the Squall: Squall, an Anchor, two numbers.
	_stack(state, [Card.squall(), Card.anchor(), Card.number(2), Card.number(3)])
	state.hit()  # actor pulls the Squall into the pending slot
	assert_eq(state.phase, GameState.Phase.ACTION_PENDING, "the Squall is pending")
	var target := Bot.choose_action_target(state, actor)  # bot's real decision
	assert_eq(target, victim, "the bot targets the seat we stacked against")
	return {"r": state.use_action_on(target), "tname": state.players[target].name}


# ---------------------------------------------------------------- the marker

func test_a_flipped_action_in_a_forced_squall_draw_is_marked_discarded() -> void:
	## The core contract: a genuine Squall whose forced draw turns up an Anchor
	## renders that entry with the ' — discarded' marker, through the one helper
	## both the human `action` handler and the bot turn now share.
	var bundle := _bot_squall_flipping_an_anchor()
	var r: Dictionary = bundle["r"]
	var lines: Array[String] = Session._squall_draw_lines(r["results"], bundle["tname"])
	assert_eq(lines.size(), 3, "three forced draws: the Anchor, then two numbers")
	assert_eq(lines[0], "  Anchor" + DISCARD_MARK,
		"the flipped Anchor carries the discarded marker (identical for any seat)")
	assert_eq(lines[1], "  2", "a plain forced draw prints just the card name")
	assert_eq(lines[2], "  3", "and so does the next one")


func test_the_shared_helper_renders_all_four_branches_identically() -> void:
	## _bot_action and _cmd_action both emit a Squall through _squall_draw_lines, so
	## every branch's exact text (bust / parachute / discarded / plain) is now a
	## single source.  Pin all four so a future edit cannot drift one caller's
	## wording away from the other's.
	var results := [
		{"card": Card.number(11), "busted": true, "survived_parachute": false,
			"discarded_action": false},
		{"card": Card.parachute(), "busted": false, "survived_parachute": true,
			"discarded_action": false},
		{"card": Card.anchor(), "busted": false, "survived_parachute": false,
			"discarded_action": true},
		{"card": Card.number(7), "busted": false, "survived_parachute": false,
			"discarded_action": false},
	]
	var lines: Array[String] = Session._squall_draw_lines(results, "Bot 2")
	assert_eq(lines[0], "  11 — BUST!", "the bust branch")
	assert_eq(lines[1], "  Parachute — Parachute saves Bot 2!", "the parachute branch")
	assert_eq(lines[2], "  Anchor" + DISCARD_MARK, "the discarded-action branch")
	assert_eq(lines[3], "  7", "the plain branch")


func test_no_marker_when_a_forced_draw_flips_nothing() -> void:
	## Guard against a false positive: ordinary number draws in a Squall must NOT
	## pick up the marker (discarded_action is false on those entries).
	var bundle := _bot_squall_flipping_an_anchor()
	var r: Dictionary = bundle["r"]
	var lines: Array[String] = Session._squall_draw_lines(r["results"], bundle["tname"])
	# lines[0] is the discarded Anchor; the two numbers after it must be bare.
	for i in range(1, lines.size()):
		assert_false(lines[i].ends_with(DISCARD_MARK),
			"plain forced draw '%s' is not marked discarded" % lines[i])

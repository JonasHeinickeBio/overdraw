extends GutTest
## Tests for the machine-readable snapshot in res://scripts/cli/report.gd.
##
## CliReport.snapshot(state) is the contract an agent reads when the CLI runs in
## `json` mode: a pure, JSON-safe Dictionary describing the whole game.  These
## tests pin that shape against fixed-seed games (never seed 0, which the engine
## reseeds from the clock) and check that building a snapshot never mutates the
## game — that purity is the whole point of keeping it out of the CLI SceneTree
## loop (which cannot be driven from a GUT test here).


const Report := preload("res://scripts/cli/report.gd")

const TOP_KEYS := ["phase", "round_number", "deck_size", "retired", "current", "winner", "players"]
const PLAYER_KEYS := [
	"name", "total_score", "active", "banked", "busted", "parachute_held",
	"overdraw", "round_base", "round_score", "round_cards", "bust_probability",
	"projected_score",
]


# ---------------------------------------------------------------- helpers

func _game(names: Array, seed_val: int) -> GameState:
	## A started game on a fixed non-zero seed.
	var typed: Array[String] = []
	for n in names:
		typed.append(String(n))
	var state := GameState.new()
	state.start_game(typed, seed_val)
	return state


func _row(state: GameState, idx: int, cards: Array) -> PlayerState:
	## Force a known round row onto one seat (fresh, then `cards`).
	var p: PlayerState = state.players[idx]
	p.round_cards.clear()
	p.parachute_held = false
	p.overdraw = false
	p.busted = false
	p.banked = false
	p.active = true
	for c in cards:
		p.round_cards.append(c)
	return p


# ---------------------------------------------------------------- shape

func test_snapshot_has_the_documented_top_level_keys() -> void:
	var snap: Dictionary = Report.snapshot(_game(["P1", "P2", "P3"], 501))
	for key in TOP_KEYS:
		assert_true(snap.has(key), "top-level key '%s' is present" % key)
	assert_eq(snap.keys().size(), TOP_KEYS.size(), "no extra top-level keys")
	assert_eq(snap["phase"], "TURN", "a fresh game is mid-turn")
	assert_eq(int(snap["round_number"]), 1)
	assert_eq(int(snap["deck_size"]), 94 - 3, "one opening card dealt per seat")
	assert_eq(snap["players"].size(), 3)


func test_snapshot_player_rows_have_every_key() -> void:
	var snap: Dictionary = Report.snapshot(_game(["P1", "P2"], 502))
	for row in snap["players"]:
		for key in PLAYER_KEYS:
			assert_true(row.has(key), "player key '%s' is present" % key)
		assert_eq(row.keys().size(), PLAYER_KEYS.size(), "no extra player keys")


func test_snapshot_is_json_safe_round_trip() -> void:
	var snap: Dictionary = Report.snapshot(_game(["P1", "P2", "P3"], 503))
	var text := JSON.stringify(snap)
	var parsed = JSON.parse_string(text)
	assert_true(parsed is Dictionary, "the snapshot serialises to a parseable object")
	assert_eq(parsed["phase"], snap["phase"], "round trip preserves values")
	assert_eq(parsed["players"].size(), snap["players"].size())
	# A snapshot must be one line so an agent can read the tail of stdout.
	assert_false("\n" in text, "JSON.stringify of the snapshot is a single line")


# ---------------------------------------------------------------- values match the engine

func test_snapshot_values_match_the_player_and_state_methods() -> void:
	var state := _game(["P1", "P2", "P3"], 504)
	var snap: Dictionary = Report.snapshot(state)
	for i in range(state.players.size()):
		var p: PlayerState = state.players[i]
		var row: Dictionary = snap["players"][i]
		assert_eq(row["name"], p.name, "seat %d name" % i)
		assert_eq(int(row["total_score"]), p.total_score, "seat %d total" % i)
		assert_eq(bool(row["active"]), p.active, "seat %d active" % i)
		assert_eq(bool(row["banked"]), p.banked, "seat %d banked" % i)
		assert_eq(bool(row["busted"]), p.busted, "seat %d busted" % i)
		assert_eq(bool(row["parachute_held"]), p.parachute_held, "seat %d parachute" % i)
		assert_eq(bool(row["overdraw"]), p.overdraw, "seat %d overdraw" % i)
		assert_eq(int(row["round_base"]), p.round_base(), "seat %d round_base" % i)
		assert_eq(int(row["round_score"]), p.round_score(), "seat %d round_score" % i)
		assert_eq(int(row["projected_score"]), state.projected_score(i),
			"seat %d projected_score" % i)
		assert_eq(float(row["bust_probability"]), state.bust_probability(i),
			"seat %d bust_probability" % i)


func test_round_cards_are_plain_kind_value_display_dicts() -> void:
	var state := _game(["P1", "P2"], 505)
	_row(state, 0, [Card.number(7), Card.multiplier(), Card.bonus(6)])
	var row: Dictionary = Report.snapshot(state)["players"][0]
	var cards: Array = row["round_cards"]
	assert_eq(cards.size(), 3)
	assert_eq(cards[0], {"kind": "number", "value": 7, "display": "7"})
	assert_eq(cards[1], {"kind": "multiplier", "value": 2, "display": "x2"})
	assert_eq(cards[2], {"kind": "bonus", "value": 6, "display": "+6"})
	# The projected row follows the same cards the methods compute.
	assert_eq(int(row["round_base"]), 13)   # 7 + 6
	assert_eq(int(row["round_score"]), 26)   # (13) * 2


# ---------------------------------------------------------------- retired pile

func test_snapshot_exposes_retired_as_display_strings() -> void:
	## Seed 5 deals an opening Anchor to one seat, which the engine discards
	## into the retired pile (see game_state.gd `_deal_opening`).
	var state := _game(["P1", "P2", "P3"], 5)
	var snap: Dictionary = Report.snapshot(state)
	var retired: Array = snap["retired"]
	assert_eq(retired.size(), state.retired.size(),
		"retired lists every card in GameState.retired")
	assert_eq(retired, ["Anchor"], "retired entries are the card display strings")
	for entry in retired:
		assert_true(typeof(entry) == TYPE_STRING,
			"retired holds plain strings, never Card objects")


func test_snapshot_is_json_safe_with_a_non_empty_retired_pile() -> void:
	var snap: Dictionary = Report.snapshot(_game(["P1", "P2", "P3"], 5))
	var parsed = JSON.parse_string(JSON.stringify(snap))
	assert_true(parsed is Dictionary, "a snapshot with retired cards still serialises")
	assert_eq(parsed["retired"], ["Anchor"], "the retired array round-trips")


func test_snapshot_conserves_the_whole_deck() -> void:
	## The point of exposing `retired`: an agent can check the invariant the
	## engine guarantees inside a round (deck + rows + retired == 94) using only
	## the snapshot.  Seed 34 retires two opening cards, seed 9 two Parachutes.
	for seed_val in [5, 9, 16, 34, 50]:
		var state := _game(["P1", "P2", "P3"], seed_val)
		var snap: Dictionary = Report.snapshot(state)
		var rows := 0
		for row in snap["players"]:
			rows += (row["round_cards"] as Array).size()
		assert_eq(
			int(snap["deck_size"]) + rows + (snap["retired"] as Array).size(),
			Deck.TOTAL_CARDS,
			"seed %d: deck_size + rows + retired == 94" % seed_val)


# ---------------------------------------------------------------- specific states

func test_busted_seat_shows_busted_flag_and_empty_cards() -> void:
	var state := _game(["P1", "P2"], 506)
	var p := _row(state, 0, [Card.number(5), Card.bonus(10)])
	p.bust()  # the engine's own bust: clears the row, sets busted
	var row: Dictionary = Report.snapshot(state)["players"][0]
	assert_true(bool(row["busted"]), "the bust flag is reported")
	assert_eq(row["round_cards"], [], "a busted seat has no cards left in its row")
	assert_eq(int(row["round_score"]), 0, "nothing to bank after a bust")


func test_pending_action_snapshot_reports_action_pending_phase() -> void:
	var state := _game(["P1", "P2"], 507)
	state.pending_action = Card.anchor()
	state.phase = GameState.Phase.ACTION_PENDING
	var snap: Dictionary = Report.snapshot(state)
	assert_eq(snap["phase"], "ACTION_PENDING", "the phase is the human-readable name")


func test_snapshot_is_deterministic_for_a_fixed_seed() -> void:
	var a: Dictionary = Report.snapshot(_game(["P1", "P2", "P3"], 508))
	var b: Dictionary = Report.snapshot(_game(["P1", "P2", "P3"], 508))
	assert_eq(JSON.stringify(a), JSON.stringify(b),
		"the same seed produces byte-identical snapshots")


# ---------------------------------------------------------------- purity

func test_snapshot_does_not_mutate_the_game() -> void:
	## Building a snapshot must be a pure read: the target-invalid / bad-command
	## paths in the CLI are unchanged because nothing here touches state.
	var state := _game(["P1", "P2", "P3"], 509)
	var deck_before := state.deck.size()
	var phase_before: int = state.phase
	var totals_before: Array = []
	for p in state.players:
		totals_before.append(p.total_score)
	for _i in range(3):
		Report.snapshot(state)  # read repeatedly
	assert_eq(state.deck.size(), deck_before, "deck size unchanged by a snapshot")
	assert_eq(state.phase, phase_before, "phase unchanged by a snapshot")
	for i in range(state.players.size()):
		assert_eq(state.players[i].total_score, totals_before[i],
			"seat %d total unchanged by a snapshot" % i)


func test_game_over_snapshot_reports_the_winner() -> void:
	## Play a fixed-seed bot game to the end and check the winner fields line up
	## with the engine, so an agent can trust `winner` and GAME_OVER.
	var state := _game(["Bot 1", "Bot 2", "Bot 3"], 510)
	var bots := [
		Bot.from_profile(Bot.Profile.RECKLESS),
		Bot.from_profile(Bot.Profile.BALANCED),
		Bot.from_profile(Bot.Profile.CAUTIOUS),
	]
	var guard := 0
	while state.phase != GameState.Phase.GAME_OVER and guard < 100000:
		guard += 1
		match state.phase:
			GameState.Phase.TURN:
				var idx := state.current
				if bots[idx % bots.size()].decide_hit(state, idx):
					state.hit()
				else:
					state.stay()
			GameState.Phase.ACTION_PENDING:
				var t := Bot.choose_action_target(state, state.current)
				if t >= 0:
					state.use_action_on(t)
				else:
					state.discard_action()
			GameState.Phase.ROUND_END:
				state.next_round()
			_:
				break
	assert_eq(state.phase, GameState.Phase.GAME_OVER, "the seeded game finished")
	var snap: Dictionary = Report.snapshot(state)
	assert_eq(snap["phase"], "GAME_OVER")
	assert_eq(int(snap["winner"]), state.winner)
	assert_gte(int(snap["winner"]), 0, "a winner is recorded")
	assert_gte(int(snap["players"][state.winner]["total_score"]), GameState.TARGET_SCORE)

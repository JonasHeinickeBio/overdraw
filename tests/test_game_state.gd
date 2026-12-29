extends GutTest
## GameState state-machine tests — the pure rules engine driving turns, draws,
## action cards and round/game endings.
## Covers res://scripts/core/game_state.gd.
##
## Every test uses a FIXED, non-zero seed (seed 0 means "time-based" in
## start_game, which would make the run non-reproducible) and stacks the deck
## via _stack() so the cards that matter are known rather than shuffled in.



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
	## Replaces the deck with `cards` (an Array of Card) in DRAW ORDER.
	## The parameter is untyped on purpose: Godot will not pass an untyped array
	## literal where an `Array[Card]` is declared, while append() onto the typed
	## `_cards` array checks each element at runtime.
	##
	## Deck.draw() is _cards.pop_back(), so the LAST appended element is drawn
	## first: append in reverse of the desired draw order.  `_cards` is only
	## private by naming convention, which is what makes this possible.
	state.deck._cards.clear()
	for i in range(cards.size() - 1, -1, -1):
		state.deck._cards.append(cards[i])


func _fresh(state: GameState, idx: int) -> PlayerState:
	## Puts a player into a known EMPTY round state (their opening card is
	## random, so it has to be removed before asserting on a hand).
	var p: PlayerState = state.players[idx]
	p.round_cards.clear()
	p.parachute_held = false
	p.overdraw = false
	p.busted = false
	p.banked = false
	p.active = true
	return p


func _give(state: GameState, idx: int, cards: Array) -> PlayerState:
	## Puts a player into a known round state holding exactly `cards`.
	var p := _fresh(state, idx)
	for c in cards:
		p.round_cards.append(c)
	return p


func _number_row(low: int, high: int) -> Array:
	## Distinct number cards low..high, for building a known hand.
	var out: Array = []
	for n in range(low, high + 1):
		out.append(Card.number(n))
	return out


func _in_play_other_than(state: GameState, idx: int) -> int:
	## First player other than idx still in the round (an action target).
	for i in range(state.players.size()):
		if i != idx and state.is_player_in_turn(state.players[i]):
			return i
	return -1


func _hands(state: GameState) -> String:
	## Every row as one string, for determinism comparisons.
	var parts: Array[String] = []
	for p in state.players:
		var cards: Array[String] = []
		for c in p.round_cards:
			cards.append(c.display_name())
		var flag := "p" if p.parachute_held else "-"
		parts.append("%s[%s]" % [flag, ",".join(cards)])
	return "|".join(parts)


func _deck_order(state: GameState) -> String:
	var parts: Array[String] = []
	for c in state.deck.cards():
		parts.append(c.display_name())
	return ",".join(parts)


# ---------------------------------------------------------------- start_game

func test_start_game_enters_the_turn_phase_and_deals_openings() -> void:
	var state := _game(3, 11)
	assert_eq(state.phase, GameState.Phase.TURN, "play begins on the first turn")
	assert_eq(state.round_number, 1)
	assert_eq(state.players.size(), 3, "one PlayerState per name")
	assert_eq(state.deck.size(), Deck.TOTAL_CARDS - state.players.size(),
		"an opening card leaves the deck for every player, even a discarded one")
	assert_eq(state.winner, -1, "nobody has won yet")
	assert_null(state.pending_action, "no action is pending before the first draw")
	assert_true(state.current >= 0 and state.current < state.players.size(),
		"a seat is marked current")


func test_opening_deal_gives_at_most_one_kept_card() -> void:
	for seed_val in [11, 12, 13, 14, 15]:
		var state := _game(3, seed_val)
		for i in range(state.players.size()):
			var p: PlayerState = state.players[i]
			assert_lte(p.round_cards.size(), 1,
				"seed %d player %d: one opening card at most" % [seed_val, i])
			assert_false(p.busted, "a single opening card cannot bust")
			assert_false(p.banked, "an opening card never banks on its own")
			assert_eq(p.total_score, 0, "a new game starts from zero")
			assert_true(p.active, "everyone opens the round in play")


# ---------------------------------------------------------------- turn order

func test_the_dealer_seat_acts_first_in_round_1() -> void:
	var state := _game(3, 21)
	assert_eq(state.round_number, 1, "start_game deals the first round")
	assert_eq(state.current, 0,
		"seat 0 is the dealer of round 1 and takes the first turn")
	assert_true(state.is_player_in_turn(state.players[state.current]),
		"the dealer is in play, so the opening deal did not consume their turn")


func test_next_round_rotates_the_dealer_who_then_acts_first() -> void:
	var state := _game(3, 22)
	assert_eq(state.current, 0, "round 1: dealer seat 0 acts first")
	# Play every round out by staying, so next_round() is called from ROUND_END
	# the way the frontends do it.  Dealer of round r is seat (r-1) % 3.
	for expected_dealer in [1, 2, 0]:
		var guard := 0
		while state.phase == GameState.Phase.TURN and guard < 50:
			guard += 1
			state.stay()
		assert_eq(state.phase, GameState.Phase.ROUND_END, "staying empties the round")
		state.next_round()
		assert_eq(state.current, expected_dealer,
			"round %d: dealer seat %d acts first" % [state.round_number, expected_dealer])


func test_two_player_games_alternate_the_dealer_seat() -> void:
	var state := _game(2, 23)
	assert_eq(state.current, 0, "round 1: seat 0 deals and acts first")
	var guard := 0
	while state.phase == GameState.Phase.TURN and guard < 20:
		guard += 1
		state.stay()
	assert_eq(state.phase, GameState.Phase.ROUND_END)
	state.next_round()
	assert_eq(state.round_number, 2)
	assert_eq(state.current, 1, "round 2: seat 1 is the dealer and acts first")


# ---------------------------------------------------------------- determinism

func test_same_seed_reproduces_the_same_game() -> void:
	var a := _game(3, 777)
	var b := _game(3, 777)
	assert_eq(_hands(a), _hands(b),
		"the same seed and seats must deal the same opening rows")
	assert_eq(_deck_order(a), _deck_order(b),
		"the same seed must shuffle the same deck")
	assert_eq(a.current, b.current, "the same dealer rotation")


func test_different_seed_changes_the_deck() -> void:
	var a := _game(3, 777)
	var b := _game(3, 778)
	assert_ne(_deck_order(a), _deck_order(b),
		"a different seed must not replay the same order")


# ---------------------------------------------------------------- staying out

func test_everyone_staying_ends_the_round_and_banks_their_rows() -> void:
	var state := _game(3, 55)
	var expected := {}
	var guard := 0
	while state.phase == GameState.Phase.TURN and guard < 50:
		guard += 1
		var idx := state.current
		expected[idx] = state.projected_score(idx)
		state.stay()
	assert_lt(guard, 50, "staying three times should close the round")
	assert_eq(state.phase, GameState.Phase.ROUND_END, "no players left -> round ends")
	for i in range(state.players.size()):
		var p: PlayerState = state.players[i]
		assert_true(p.banked or p.busted, "player %d is out of the round" % i)
		if not p.busted:
			assert_eq(p.total_score, int(expected.get(i, 0)),
				"player %d banked exactly the round score it held" % i)
		assert_eq(p.total_score, p.round_score(),
			"round one: the banked total is still visible in the row")


func test_a_round_of_small_rows_does_not_end_the_game() -> void:
	var state := _game(3, 56)
	var guard := 0
	while state.phase == GameState.Phase.TURN and guard < 50:
		guard += 1
		state.stay()
	assert_eq(state.phase, GameState.Phase.ROUND_END)
	assert_eq(state.winner, -1, "no winner while every total is below 200")
	for i in range(state.players.size()):
		assert_lt(state.players[i].total_score, GameState.TARGET_SCORE)


# ---------------------------------------------------------------- busting

func test_drawing_a_duplicate_number_busts_the_player() -> void:
	var state := _game(3, 31)
	var idx := state.current
	var p := _give(state, idx, _number_row(6, 6))
	# A duplicate of the 6 in hand, then two cards nobody can bust on.
	_stack(state, [Card.number(6), Card.number(2), Card.number(3)])
	var r: Dictionary = state.hit()
	assert_true(bool(r["busted"]), "the duplicate busts")
	assert_false(bool(r["added"]), "the busting card is not kept")
	assert_false(bool(r["survived_parachute"]))
	assert_eq(p.round_cards.size(), 0, "the whole row is lost")
	assert_true(p.busted)
	assert_false(p.active, "a busted player is out of the round")
	assert_eq(p.lost, 6, "the 6 in hand is what was lost")
	assert_gt(p.lost, 0)
	assert_eq(state.deck.size(), 2, "only the duplicate was drawn")


func test_a_bust_passes_the_turn_to_the_next_player_in_play() -> void:
	var state := _game(3, 32)
	var idx := state.current
	_give(state, idx, _number_row(6, 6))
	_stack(state, [Card.number(6), Card.number(2), Card.number(3)])
	var r: Dictionary = state.hit()
	assert_true(bool(r["busted"]))
	assert_eq(state.phase, GameState.Phase.TURN, "the round continues with the others")
	# Engine spec: hit() hands over after resolving the bust, so the next
	# caller acts for a player who is still in the round.
	assert_ne(state.current, idx, "the turn moves off the busted player")
	assert_true(state.is_player_in_turn(state.players[state.current]),
		"the new current player can act")


func test_parachute_cancels_a_duplicate_and_spends_itself() -> void:
	var state := _game(3, 33)
	var idx := state.current
	var p := _give(state, idx, _number_row(6, 6))
	p.parachute_held = true
	_stack(state, [Card.number(6), Card.number(2), Card.number(3)])
	var r: Dictionary = state.hit()
	assert_true(bool(r["survived_parachute"]), "the Parachute eats the duplicate")
	assert_false(bool(r["busted"]), "the player survives")
	assert_false(bool(r["added"]), "the duplicate is discarded, not kept")
	assert_false(p.parachute_held, "the Parachute is spent")
	assert_false(p.busted)
	assert_eq(p.round_cards.size(), 1, "the row is untouched")
	assert_eq(p.round_score(), 6)
	assert_eq(state.phase, GameState.Phase.TURN)
	assert_ne(state.current, idx, "the turn passes on")


func test_parachute_is_not_spent_by_a_safe_card() -> void:
	var state := _game(3, 34)
	var idx := state.current
	var p := _give(state, idx, _number_row(6, 6))
	p.parachute_held = true
	_stack(state, [Card.number(2)])
	var r: Dictionary = state.hit()
	assert_true(bool(r["added"]))
	assert_false(bool(r["survived_parachute"]))
	assert_true(p.parachute_held, "still held for a later duplicate")
	assert_eq(p.round_score(), 8)


# ---------------------------------------------------------------- overdraw

func test_seventh_unique_number_triggers_the_overdraw_bonus() -> void:
	var state := _game(3, 41)
	var idx := state.current
	var p := _give(state, idx, _number_row(1, 6))
	assert_false(p.overdraw, "six unique numbers is not yet an Overdraw")
	_stack(state, [Card.number(7), Card.number(8)])
	var r: Dictionary = state.hit()
	assert_true(bool(r["overdraw"]), "the seventh unique number is announced")
	assert_true(p.overdraw)
	assert_eq(p.unique_numbers().size(), Card.OVERDRAW_COUNT)
	assert_eq(p.round_base(), 28, "1+2+...+7")
	assert_eq(p.round_score(), 28 + Card.OVERDRAW_BONUS, "+15 on top")
	assert_eq(p.round_score(), 43)
	assert_eq(state.phase, GameState.Phase.TURN,
		"the round continues: Overdraw is a bonus, not an ending")
	assert_false(bool(r["busted"]))
	assert_ne(state.current, idx, "and the turn still passes on")


func test_overdraw_bonus_is_not_awarded_twice() -> void:
	var state := _game(3, 42)
	var idx := state.current
	var p := _give(state, idx, _number_row(1, 6))
	_stack(state, [Card.number(7), Card.number(8)])
	var first: Dictionary = state.hit()
	assert_true(bool(first["overdraw"]))
	var next_idx := state.current
	assert_ne(next_idx, idx)
	# Back to the player holding the Overdraw for their second draw.
	state.current = idx
	var second: Dictionary = state.hit()
	assert_false(bool(second["overdraw"]),
		"a later unique number does not re-award the bonus")
	assert_true(p.overdraw, "the flag stays set for scoring")
	assert_eq(p.round_score(), 36 + Card.OVERDRAW_BONUS, "one +15 only")


# ---------------------------------------------------------------- actions

func test_anchor_pending_and_forcing_a_target_to_bank() -> void:
	var state := _game(3, 51)
	var idx := state.current
	var actor := _give(state, idx, _number_row(4, 4))
	_stack(state, [Card.anchor(), Card.number(9)])
	var r: Dictionary = state.hit()
	assert_true(bool(r["pending"]), "the Anchor waits for a target")
	assert_false(bool(r["added"]))
	assert_eq(state.phase, GameState.Phase.ACTION_PENDING)
	assert_not_null(state.pending_action)
	assert_eq(state.pending_action.kind, Card.Kind.ANCHOR)
	assert_eq(state.current, idx, "the actor keeps the turn while choosing")
	assert_eq(state.deck.size(), 1, "drawing the Anchor consumed one card")

	var target := _in_play_other_than(state, idx)
	assert_ne(target, -1, "there is an opponent to anchor")
	var held := _give(state, target, _number_row(2, 3))
	var res: Dictionary = state.use_action_on(target)
	var played: Card = res["card"]
	assert_eq(int(res["target"]), target)
	assert_eq(played.kind, Card.Kind.ANCHOR, "the played card is reported")
	assert_true(held.banked, "the target is forced to bank")
	assert_false(held.active, "and is out of the round")
	assert_false(held.busted, "an Anchor is not a bust")
	assert_eq(held.round_score(), 5, "their row is banked as it stood")
	assert_eq(state.phase, GameState.Phase.TURN, "the actor's turn continues")
	assert_eq(state.current, idx)
	assert_null(state.pending_action, "the action is consumed")
	assert_eq(actor.round_score(), 4, "the Anchor never entered the actor's row")
	assert_eq(state.deck.size(), 1, "the Anchor drew no extra cards")


func test_squall_forces_the_target_to_draw_three() -> void:
	var state := _game(3, 61)
	var idx := state.current
	_give(state, idx, _number_row(4, 4))
	var target := _in_play_other_than(state, idx)
	var forced := _fresh(state, target)  # empty row: all three draws are safe
	_stack(state, [Card.squall(), Card.number(2), Card.number(5), Card.number(9)])
	var r: Dictionary = state.hit()
	assert_true(bool(r["pending"]))
	assert_eq(state.pending_action.kind, Card.Kind.SQUALL)
	var res: Dictionary = state.use_action_on(target)
	var results: Array = res["results"]
	assert_eq(results.size(), 3, "Squall forces exactly three draws")
	assert_eq(state.deck.size(), 0, "the whole stacked deck was drawn")
	for i in range(3):
		var entry: Dictionary = results[i]
		assert_false(bool(entry["busted"]))
		assert_true(bool(entry["added"]))
	assert_eq(forced.round_cards.size(), 3, "all three cards stayed in the row")
	assert_eq(forced.round_score(), 16, "2+5+9")
	assert_false(forced.busted)
	assert_false(forced.banked, "Squall does not bank anybody")
	assert_eq(state.phase, GameState.Phase.TURN, "the actor's turn continues")
	assert_eq(state.current, idx)


func test_squall_stops_forcing_once_the_target_busts() -> void:
	var state := _game(3, 62)
	var idx := state.current
	_give(state, idx, _number_row(4, 4))
	var target := _in_play_other_than(state, idx)
	var victim := _fresh(state, target)
	# 3 is safe, the second 3 busts, 11 must never be drawn.
	_stack(state, [Card.squall(), Card.number(3), Card.number(3), Card.number(11)])
	state.hit()
	var res: Dictionary = state.use_action_on(target)
	var results: Array = res["results"]
	assert_eq(results.size(), 2, "forcing stops at the bust")
	assert_false(bool(results[0]["busted"]), "the first draw is safe")
	assert_true(bool(results[1]["busted"]), "the duplicate busts")
	assert_true(victim.busted)
	assert_eq(victim.round_cards.size(), 0)
	assert_eq(victim.lost, 3, "only the first 3 was on the row when it busted")
	assert_eq(state.deck.size(), 1, "the stacked 11 was not drawn")
	assert_eq(state.deck.peek_top().value, 11)
	assert_eq(state.phase, GameState.Phase.TURN, "the actor still has their turn")
	assert_eq(state.current, idx)


func test_discard_action_drops_the_pending_card_without_effect() -> void:
	var state := _game(3, 71)
	var idx := state.current
	_give(state, idx, _number_row(4, 4))
	_stack(state, [Card.anchor(), Card.number(9)])
	state.hit()
	assert_eq(state.phase, GameState.Phase.ACTION_PENDING)
	state.discard_action()
	assert_eq(state.phase, GameState.Phase.TURN, "dropping the action resumes the turn")
	assert_null(state.pending_action, "the card is gone")
	assert_eq(state.current, idx, "still the actor's turn")
	assert_eq(state.deck.size(), 1, "nothing else was drawn")
	for i in range(state.players.size()):
		if i == idx:
			continue
		assert_false(state.players[i].banked,
			"player %d was not banked by a dropped Anchor" % i)
		assert_false(state.players[i].busted)


# ---------------------------------------------------------------- game over

func test_first_row_to_cross_200_ends_the_game() -> void:
	var state := _game(3, 81)
	var champ := 1
	for i in range(state.players.size()):
		var p := _fresh(state, i)
		p.total_score = GameState.TARGET_SCORE - 1  # 199: one round from winning
		if i != champ:
			p.banked = true  # already sat out this round with an empty row
			p.active = false
	var winner := _give(state, champ, [Card.number(9), Card.number(11)])
	state.current = champ
	state.phase = GameState.Phase.TURN
	state.stay()
	assert_eq(state.phase, GameState.Phase.GAME_OVER, "crossing 200 ends the game")
	assert_eq(state.winner, champ, "the player who crossed 200 wins")
	assert_eq(winner.total_score, 219, "199 + 20")
	assert_gte(winner.total_score, GameState.TARGET_SCORE)
	for i in range(state.players.size()):
		if i != champ:
			assert_eq(state.players[i].total_score, 199,
				"an empty row banks nothing, so 199 stays short")
			assert_lt(state.players[i].total_score, GameState.TARGET_SCORE)
	assert_eq(state.round_number, 1, "the game ends inside the round that won it")


func test_next_round_resets_rows_and_keeps_totals() -> void:
	var state := _game(2, 91)
	var idx := state.current
	_give(state, idx, [Card.number(7), Card.bonus(6)])
	var other := _in_play_other_than(state, idx)
	_give(state, other, [Card.number(2)])
	var before := {}
	for i in range(state.players.size()):
		before[i] = state.players[i].total_score
	var guard := 0
	while state.phase == GameState.Phase.TURN and guard < 20:
		guard += 1
		state.stay()
	assert_eq(state.phase, GameState.Phase.ROUND_END)
	var expected := {}
	for i in range(state.players.size()):
		expected[i] = int(before[i]) + state.players[i].round_score()
	state.next_round()
	assert_eq(state.phase, GameState.Phase.TURN, "the next round begins immediately")
	assert_eq(state.round_number, 2)
	assert_eq(state.deck.size(), Deck.TOTAL_CARDS - state.players.size(),
		"a fresh 94-card deck is used")
	for i in range(state.players.size()):
		var p: PlayerState = state.players[i]
		assert_eq(p.total_score, int(expected[i]),
			"the banked score carried over into the new round")
		assert_true(p.active, "everyone is back in play")
		assert_false(p.banked)
		assert_false(p.busted)
		assert_false(p.parachute_held, "the Parachute does not survive the round")
		assert_false(p.overdraw)
		assert_eq(p.lost, 0)
		assert_lte(p.round_cards.size(), 1, "only the new opening card, if any")

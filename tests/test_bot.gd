extends GutTest
## Bot decision tests — the EV model, the "don't throw a won game" guard,
## profile thresholds, action targeting, and a whole-game simulation.
## Covers res://scripts/core/bot.gd against the real GameState.
##
## The decision rule under test:
##   EV = (1 - p) * g - p * s   with p = bust probability of the next draw,
##   g = mean value of the number cards still safely drawable, s = the round
##   score at stake.  Hit when EV > threshold (RECKLESS -2, BALANCED 0,
##   CAUTIOUS +3), and never when banking now would win and p > 0.10.


const SIM_GUARD := 10000  # iterations before a simulated game is called stuck


# ---------------------------------------------------------------- helpers

func _game(player_count: int, seed_val: int) -> GameState:
	## A started game with deterministic seats named P1..Pn.  Fixed non-zero
	## seeds only: seed 0 is time-based inside start_game.
	var names: Array[String] = []
	for i in range(player_count):
		names.append("P%d" % (i + 1))
	var state := GameState.new()
	state.start_game(names, seed_val)
	return state


func _stack(state: GameState, cards: Array) -> void:
	## Replaces the deck with `cards` (an Array of Card) in DRAW ORDER.
	## Deck.draw() pops the END of _cards, so the list is appended in reverse.
	## The parameter is untyped on purpose: Godot will not pass an untyped array
	## literal where an `Array[Card]` is declared.
	state.deck._cards.clear()
	for i in range(cards.size() - 1, -1, -1):
		state.deck._cards.append(cards[i])


func _give(state: GameState, idx: int, cards: Array) -> PlayerState:
	## Known round state for one seat: empty row, then `cards`.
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


func _bots() -> Array[Bot]:
	var out: Array[Bot] = [
		Bot.from_profile(Bot.Profile.RECKLESS),
		Bot.from_profile(Bot.Profile.BALANCED),
		Bot.from_profile(Bot.Profile.CAUTIOUS),
	]
	return out


func _profile_name(bot: Bot) -> String:
	return str(Bot.Profile.keys()[bot.profile])


## A deck of 10 cards where 8 bust a holder of the 5 (p = 0.8) while the two
## safe cards average 11.5 points, i.e. EV = 0.2*11.5 - 0.8*5 = -1.7.  That EV
## beats RECKLESS's -2 threshold, so a RECKLESS bot only stays when the
## protect-the-win guard fires.
func _stack_eight_risky_two_huge(state: GameState) -> void:
	var cards: Array = []
	for _i in range(8):
		cards.append(Card.number(5))
	cards.append(Card.number(11))
	cards.append(Card.number(12))
	_stack(state, cards)


# ---------------------------------------------------------------- protect the win

func test_reckless_bot_protects_a_game_it_could_bank_and_win() -> void:
	var state := _game(3, 201)
	var idx := state.current
	var p := _give(state, idx, [Card.number(5)])
	p.total_score = 195
	_stack_eight_risky_two_huge(state)
	# Preconditions of the guard, spelled out so a failure says which moved.
	assert_gte(p.total_score + state.projected_score(idx), GameState.TARGET_SCORE,
		"banking right now would win the game")
	assert_gt(state.bust_probability(idx), Bot.PROTECT_BUST_P,
		"and the next draw is a real risk")
	assert_false(Bot.from_profile(Bot.Profile.RECKLESS).decide_hit(state, idx),
		"a won game is never risked, however reckless the profile")
	assert_false(Bot.from_profile(Bot.Profile.BALANCED).decide_hit(state, idx))
	assert_false(Bot.from_profile(Bot.Profile.CAUTIOUS).decide_hit(state, idx))


func test_low_risk_on_the_verge_of_a_win_still_hits() -> void:
	# Same hand and score, but a deck with almost nothing to bust on: the guard
	# must not turn into "always stay" when p is trivial.
	var state := _game(3, 202)
	var idx := state.current
	var p := _give(state, idx, [Card.number(5)])
	p.total_score = 195
	var cards: Array = [Card.number(5)]
	for n in range(9, 13):
		for _i in range(3):
			cards.append(Card.number(n))
	_stack(state, cards)
	assert_lt(state.bust_probability(idx), Bot.PROTECT_BUST_P,
		"1 risky card out of 13 draws")
	assert_true(Bot.from_profile(Bot.Profile.RECKLESS).decide_hit(state, idx),
		"below the risk threshold the bot plays for the win")


# ---------------------------------------------------------------- EV thresholds

func test_only_reckless_takes_a_marginal_ev() -> void:
	# No game to protect here, so the profile thresholds alone decide:
	# EV = 0.2*11.5 - 0.8*5 = -1.7, i.e. over RECKLESS's -2 but under the others.
	var state := _game(3, 203)
	var idx := state.current
	var p := _give(state, idx, [Card.number(5)])
	p.total_score = 15
	_stack_eight_risky_two_huge(state)
	assert_lt(state.projected_score(idx) + 15, GameState.TARGET_SCORE,
		"the protect-the-win guard is out of play")
	assert_true(Bot.from_profile(Bot.Profile.RECKLESS).decide_hit(state, idx),
		"-1.7 EV clears the reckless threshold")
	assert_false(Bot.from_profile(Bot.Profile.BALANCED).decide_hit(state, idx),
		"-1.7 EV is below 0")
	assert_false(Bot.from_profile(Bot.Profile.CAUTIOUS).decide_hit(state, idx),
		"-1.7 EV is below +3")


func test_a_safe_rich_deck_is_worth_a_hit_for_everyone() -> void:
	var state := _game(3, 204)
	var idx := state.current
	_give(state, idx, [Card.number(1)])
	var cards: Array = []
	for n in range(8, 13):
		for _i in range(4):
			cards.append(Card.number(n))
	_stack(state, cards)
	assert_eq(state.bust_probability(idx), 0.0, "no duplicate of the 1 is left")
	for bot in _bots():
		assert_true(bot.decide_hit(state, idx),
			"%s takes a free +10 EV draw" % _profile_name(bot))


func test_bot_never_chases_when_no_number_can_be_gained() -> void:
	# Only actions and modifiers left in the deck: g == 0, so hitting is pure
	# risk with no upside for any profile.
	var state := _game(3, 205)
	var idx := state.current
	_give(state, idx, [Card.number(7)])
	_stack(state, [Card.bonus(6), Card.bonus(10), Card.multiplier(),
		Card.anchor(), Card.squall(), Card.parachute()])
	assert_eq(state.bust_probability(idx), 0.0)
	for bot in _bots():
		assert_false(bot.decide_hit(state, idx),
			"%s stays with nothing left to gain" % _profile_name(bot))


func test_bot_stops_when_it_holds_every_number() -> void:
	var state := _game(3, 206)
	var idx := state.current
	var full: Array = []
	for n in range(0, Card.MAX_NUMBER + 1):
		full.append(Card.number(n))
	var p := _give(state, idx, full)
	_stack(state, [Card.number(3), Card.number(9)])
	assert_eq(p.unique_numbers().size(), Card.MAX_NUMBER + 1)
	assert_eq(state.bust_probability(idx), 1.0, "any number draw is a duplicate")
	for bot in _bots():
		assert_false(bot.decide_hit(state, idx),
			"%s banks rather than bust for certain" % _profile_name(bot))


# ---------------------------------------------------------------- action targets

func test_choose_action_target_picks_the_biggest_row() -> void:
	var state := _game(3, 207)
	_give(state, 0, [Card.number(2)])
	_give(state, 1, [Card.number(5)])
	_give(state, 2, [Card.number(9), Card.bonus(10)])
	assert_eq(Bot.choose_action_target(state, 0), 2, "19 is the biggest row")
	_give(state, 1, [Card.number(11), Card.number(12)])
	assert_eq(Bot.choose_action_target(state, 0), 1, "23 now beats 19")
	_give(state, 1, [Card.number(11)])
	assert_eq(Bot.choose_action_target(state, 0), 2, "and back once the row shrinks")
	assert_ne(Bot.choose_action_target(state, 2), 2, "never the actor themselves")


func test_choose_action_target_ignores_players_who_are_out() -> void:
	var state := _game(3, 208)
	_give(state, 0, [Card.number(2)])
	_give(state, 1, [Card.number(12)])
	_give(state, 2, [Card.number(9)])
	var biggest := state.players[1]
	biggest.busted = true
	biggest.active = false
	assert_eq(Bot.choose_action_target(state, 0), 2,
		"a busted seat cannot be Squalled or Anchored")
	state.players[2].banked = true
	state.players[2].active = false
	assert_eq(Bot.choose_action_target(state, 0), -1,
		"with nobody in play the bot should drop the action")


# ---------------------------------------------------------------- full games

func test_bot_only_games_always_reach_game_over() -> void:
	for seed_val in [100, 101, 102]:
		var state := _game(3, seed_val)
		var bots := _bots()
		var steps := 0
		while state.phase != GameState.Phase.GAME_OVER and steps < SIM_GUARD:
			steps += 1
			if state.phase == GameState.Phase.TURN:
				_pass_turn_if_not_in_play(state)
				if state.phase == GameState.Phase.TURN:
					var idx := state.current
					if bots[idx % bots.size()].decide_hit(state, idx):
						state.hit()
						_resolve_pending(state)
					else:
						state.stay()
			elif state.phase == GameState.Phase.ACTION_PENDING:
				_resolve_pending(state)
			elif state.phase == GameState.Phase.ROUND_END:
				state.next_round()
			else:
				break  # WAITING before start_game: cannot happen here
		var label := "seed %d (after %d steps, %d rounds)" % [seed_val, steps,
			state.round_number]
		assert_lt(steps, SIM_GUARD, "the game ended on its own: " + label)
		assert_eq(state.phase, GameState.Phase.GAME_OVER,
			"the game reaches GAME_OVER: " + label)
		assert_gte(state.winner, 0, "a winner is recorded: " + label)
		assert_lt(state.winner, state.players.size(),
			"the winner index is a real seat: " + label)
		assert_gte(state.players[state.winner].total_score, GameState.TARGET_SCORE,
			"the winner crossed 200: " + label)
		var best := 0
		for i in range(state.players.size()):
			var p: PlayerState = state.players[i]
			assert_gte(p.total_score, 0, "seat %d did not go negative: %s" % [i, label])
			best = maxi(best, p.total_score)
		assert_gte(best, GameState.TARGET_SCORE,
			"GAME_OVER only happens once somebody passed 200: " + label)
		assert_gt(state.round_number, 0, "at least one round was played: " + label)


# ---------------------------------------------------------------- sim plumbing

func _resolve_pending(state: GameState) -> void:
	## Plays (or drops) an Anchor/Squall the way a bot seat would.
	if state.phase != GameState.Phase.ACTION_PENDING:
		return
	var target := Bot.choose_action_target(state, state.current)
	if target >= 0:
		state.use_action_on(target)
	else:
		state.discard_action()


func _pass_turn_if_not_in_play(state: GameState) -> void:
	## Defensive nudge for a seat that is no longer in the round.
	##
	## The engine hands the turn over as soon as a draw busts, so this is a no-op
	## on a healthy run; it is here to make the loop independent of that detail.
	## A busted player stays busted (the engine skips them when it scores the
	## round), so nothing is gifted either way.
	if state.phase != GameState.Phase.TURN:
		return
	if state.is_player_in_turn(state.players[state.current]):
		return
	state.stay()

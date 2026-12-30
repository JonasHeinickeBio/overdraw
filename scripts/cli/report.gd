class_name CliReport
extends RefCounted
## Machine-readable snapshot of a GameState, for driving the game headlessly.
##
## The CLI prints human prose by default; `json on` makes it also print one
## JSON object per command (see cli_session.gd).  This class owns that shape so
## the contract is pure data with no side effects — it reads state and returns
## a Dictionary of JSON-safe values (dict/array/string/int/float/bool, never an
## Object), and it never mutates the game.
##
## Keeping this separate from the command engine that calls it (cli_session.gd)
## means the output contract is testable on its own, without a running session.


static func snapshot(state: GameState) -> Dictionary:
	## Full machine view of one game.  See _player_view for the per-seat fields.
	var players: Array = []
	for i in range(state.players.size()):
		players.append(_player_view(state, i))
	# The retired pile as display strings, so an agent can check conservation
	# itself: deck_size + (sum of each seat's round_cards) + retired.size() == 94.
	# GameState.retired is an Array[Card] (see game_state.gd), so it is reduced
	# to the same strings a seat's row uses, never the Card objects themselves.
	var retired: Array = []
	for c in state.retired:
		retired.append(c.display_name())
	return {
		"phase": _phase_name(state),
		"round_number": state.round_number,
		"deck_size": state.deck.size() if state.deck != null else 0,
		"retired": retired,
		"current": state.current,
		"winner": state.winner,
		"players": players,
	}


static func _phase_name(state: GameState) -> String:
	return GameState.Phase.keys()[state.phase]


static func _player_view(state: GameState, i: int) -> Dictionary:
	## One seat: identity, cumulative score, round flags, the projected round
	## score, the cards in the row, and the two numbers a bot weighs (bust risk
	## and what banking now would yield).
	var p: PlayerState = state.players[i]
	var cards: Array = []
	for c in p.round_cards:
		cards.append(_card_view(c))
	return {
		"name": p.name,
		"total_score": p.total_score,
		"active": p.active,
		"banked": p.banked,
		"busted": p.busted,
		"parachute_held": p.parachute_held,
		"overdraw": p.overdraw,
		"round_base": p.round_base(),
		"round_score": p.round_score(),
		"round_cards": cards,
		"bust_probability": state.bust_probability(i),
		"projected_score": state.projected_score(i),
	}


static func _card_view(card: Card) -> Dictionary:
	## A card reduced to JSON-safe fields: its kind name lower-cased
	## ("number", "bonus", "multiplier", "anchor", "squall", "parachute"),
	## its integer value, and the string a human sees.
	return {
		"kind": Card.Kind.keys()[card.kind].to_lower(),
		"value": card.value,
		"display": card.display_name(),
	}

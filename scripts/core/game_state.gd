class_name GameState
extends RefCounted
## The complete Overdraw rules engine as a pure state machine.
##
## No engine nodes, no signals, no I/O — the UI (scenes/ui) and the CLI
## (scripts/cli) both drive this and read its state. Every method is
## deterministic given the seed, which makes the whole game testable
## headlessly (see tests/).
##
## Rules summary (see README.md for the full text):
##   - 94-card deck; first to TARGET_SCORE (200) across rounds wins.
##   - Each round every player is dealt 1 opening card, then takes turns
##     starting with the dealer seat: hit (draw) or stay (bank).
##   - Drawing a number you already hold busts you (Parachute cancels one).
##   - 7 unique numbers => Overdraw: +15, round continues.
##   - Anchor: force a target to bank. Squall: force a target to draw 3.
##   - Score = (numbers + bonuses) * multiplier + 15 if overdraw.

enum Phase { WAITING, TURN, ACTION_PENDING, ROUND_END, GAME_OVER }

const TARGET_SCORE := 200
const LOG_LIMIT := 500

var phase: Phase = Phase.WAITING
var players: Array[PlayerState] = []
var deck: Deck = null
var rng: RandomNumberGenerator = RandomNumberGenerator.new()
var current: int = 0          ## index of the player whose turn it is
var round_number: int = 0
var winner: int = -1          ## index of the winning player (GAME_OVER)
var pending_action: Card = null  ## drawn Anchor/Squall awaiting a target
var log: Array[String] = []


# ---------------------------------------------------------------- setup

func start_game(player_names: Array[String], seed_val: int = 0) -> void:
	assert(player_names.size() >= 2, "Overdraw needs at least 2 players")
	players.clear()
	for n in player_names:
		var p := PlayerState.new()
		p.name = n
		players.append(p)
	rng.seed = seed_val if seed_val != 0 else Time.get_unix_time_from_system()
	round_number = 0
	winner = -1
	log.clear()
	_add_log("New game: %s (seed %d)" % [", ".join(player_names), rng.seed])
	next_round()


func next_round() -> void:
	## Starts the next round: fresh deck, reset players, deal opening cards.
	round_number += 1
	phase = Phase.TURN
	pending_action = null
	for p in players:
		p.reset_round()  # total_score persists across rounds
	deck = Deck.build()
	deck.shuffle(rng)
	current = (round_number - 1) % players.size()  # rotating dealer order
	_add_log("--- Round %d (dealer: %s) ---" % [round_number, players[current].name])
	# The dealer seat takes the first turn: _deal_opening() only hands out
	# opening cards (no draw is resolved against a player's row, no turn ends),
	# so `current` stays on the dealer and play begins there.
	_deal_opening()


func _deal_opening() -> void:
	## One face-up card per player. Opening Anchor/Squall are discarded
	## (no meaningful target before play); Parachute is kept; everything
	## else stays in the player's row.
	for p in players:
		var c := deck.draw()
		match c.kind:
			Card.Kind.ANCHOR, Card.Kind.SQUALL:
				_add_log("%s discards opening %s" % [p.name, c.display_name()])
			Card.Kind.PARACHUTE:
				p.parachute_held = true
				_add_log("%s holds a Parachute" % p.name)
			_:
				p.round_cards.append(c)


# ---------------------------------------------------------------- turn actions

func is_player_in_turn(p: PlayerState) -> bool:
	return p.active and not p.banked and not p.busted


func hit() -> Dictionary:
	## Current player draws one card and their turn ends: {card, added, busted,
	## survived_parachute, overdraw, pending}. A bust also ends the turn — the
	## seat is out of the round and play continues with the others.
	## `card` is null when the deck is exhausted (see _no_draw_result).
	assert(phase == Phase.TURN, "hit() outside TURN phase (phase=%d)" % phase)
	var p := players[current]
	if deck.is_empty():
		_add_log("%s finds the deck exhausted" % p.name)
		var exhausted := _no_draw_result()
		_advance_turn()
		return exhausted
	var c := deck.draw()
	var result := _resolve_draw(p, c)
	result["pending"] = pending_action != null
	if pending_action != null:
		# An Anchor/Squall drawn on the turn is not resolved until the actor
		# picks a target, so the turn stays with them (phase ACTION_PENDING).
		return result
	if result["busted"]:
		_add_log("%s BUSTS on %s!" % [p.name, c.display_name()])
	else:
		_add_log("%s draws %s" % [p.name, c.display_name()])
	_advance_turn()
	return result


func stay() -> void:
	## Current player banks their round score and sits out.
	assert(phase == Phase.TURN, "stay() outside TURN phase")
	var p := players[current]
	p.banked = true
	p.active = false
	_add_log("%s stays with %d" % [p.name, p.round_score()])
	_advance_turn()


func use_action_on(target: int) -> Dictionary:
	## Plays the pending Anchor/Squall on `target` (any active player
	## except the actor). Returns {card, target, results} where results
	## holds one entry per Squall draw actually made.
	assert(phase == Phase.ACTION_PENDING, "no pending action")
	assert(target >= 0 and target < players.size(), "bad target index")
	assert(target != current, "cannot target yourself")
	var t := players[target]
	assert(t.active and not t.busted and not t.banked, "target is not in play")
	var result := {"card": pending_action, "target": target, "results": []}
	match pending_action.kind:
		Card.Kind.ANCHOR:
			t.banked = true
			t.active = false
			_add_log("%s anchors %s — forced to bank %d" % [players[current].name, t.name, t.round_score()])
		Card.Kind.SQUALL:
			_add_log("%s hits %s with Squall!" % [players[current].name, t.name])
			for _i in range(3):
				if not t.active or t.busted or deck.is_empty():
					break  # fewer than three draws when the target busts or the deck runs out
				var c := deck.draw()
				var r := _resolve_draw(t, c)
				result["results"].append(r)
				if r["busted"]:
					_add_log("%s BUSTS on %s!" % [t.name, c.display_name()])
					break
				_add_log("%s is forced to draw %s" % [t.name, c.display_name()])
	pending_action = null
	phase = Phase.TURN  # the actor's turn continues after playing an action
	return result


func discard_action() -> void:
	## Drops the pending Anchor/Squall instead of playing it.
	assert(phase == Phase.ACTION_PENDING, "no pending action")
	_add_log("%s drops the %s" % [players[current].name, pending_action.display_name()])
	pending_action = null
	phase = Phase.TURN


# ---------------------------------------------------------------- internals

## Result dict for a draw that could not happen because the deck is empty.
## Same keys as _resolve_draw's output plus hit()'s "pending"; `card` is null,
## which every frontend must tolerate.
func _no_draw_result() -> Dictionary:
	return {
		"card": null, "added": false, "busted": false,
		"survived_parachute": false, "overdraw": false, "pending": false,
	}


func _resolve_draw(p: PlayerState, c: Card) -> Dictionary:
	## Applies a drawn card to player p. Mutates state; returns a result dict.
	var result := {
		"card": c, "added": false, "busted": false,
		"survived_parachute": false, "overdraw": false,
	}
	match c.kind:
		Card.Kind.NUMBER:
			if p.has_number(c.value):
				if p.parachute_held:
					p.parachute_held = false
					result["survived_parachute"] = true
					_add_log("%s spends the Parachute on a duplicate %s" % [p.name, c.display_name()])
				else:
					p.bust()
					result["busted"] = true
			else:
				p.round_cards.append(c)
				result["added"] = true
				if p.unique_numbers().size() == Card.OVERDRAW_COUNT and not p.overdraw:
					p.overdraw = true
					result["overdraw"] = true
					_add_log("%s hits OVERDRAW! (+%d at scoring)" % [p.name, Card.OVERDRAW_BONUS])
		Card.Kind.BONUS, Card.Kind.MULTIPLIER:
			p.round_cards.append(c)
			result["added"] = true
		Card.Kind.PARACHUTE:
			p.parachute_held = true
			result["added"] = true
		Card.Kind.ANCHOR, Card.Kind.SQUALL:
			pending_action = c
			phase = Phase.ACTION_PENDING
	return result


func _advance_turn() -> void:
	## Moves to the next player still in the round; ends the round if none.
	if phase == Phase.ACTION_PENDING:
		return
	current = _wrap(current + 1)
	var guard := 0
	while not is_player_in_turn(players[current]) and guard < players.size():
		current = _wrap(current + 1)
		guard += 1
	if not is_player_in_turn(players[current]):
		end_round()


func end_round() -> void:
	## Scores everyone who did not bust; checks the win condition.
	phase = Phase.ROUND_END
	for i in range(players.size()):
		var p := players[i]
		if p.busted:
			_add_log("%s loses the round (%d lost)" % [p.name, p.lost])
			continue
		var gained := p.round_score()
		p.total_score += gained
		_add_log("%s banks %d (total %d)" % [p.name, gained, p.total_score])
	var champion := -1
	var best := -1
	for i in range(players.size()):
		if players[i].total_score >= TARGET_SCORE and players[i].total_score > best:
			best = players[i].total_score
			champion = i
	if champion >= 0:
		winner = champion
		phase = Phase.GAME_OVER
		_add_log("*** %s WINS with %d! ***" % [players[champion].name, best])


func _wrap(i: int) -> int:
	return i % players.size()


func _add_log(line: String) -> void:
	log.append(line)
	if log.size() > LOG_LIMIT:
		log.pop_front()


# ---------------------------------------------------------------- analysis helpers (bot + UI)

## Probability that the next number drawn for player i is a duplicate
## (i.e. busts them), based on cards still in the deck.
func bust_probability(i: int) -> float:
	if deck.is_empty():
		return 1.0
	var counts := deck.remaining_number_counts()
	var dup := 0
	for n in players[i].unique_numbers():
		dup += counts.get(n, 0)
	return float(dup) / float(deck.size())


## Points player i would bank if they stayed right now.
func projected_score(i: int) -> int:
	return players[i].round_score()
class_name PlayerState
extends RefCounted
## Per-player state for one game of Overdraw. Pure data — no engine nodes.

var name: String = ""

## Cumulative score across finished rounds.
var total_score: int = 0

## Cards collected this round (numbers, bonuses, multipliers).
var round_cards: Array[Card] = []

## Round flags.
var banked: bool = false      ## chose to stay; score locked in for this round
var busted: bool = false      ## drew a duplicate; lost the round
var active: bool = true       ## still eligible to act this round
var parachute_held: bool = false
var overdraw: bool = false    ## reached 7 unique numbers this round
var lost: int = 0             ## points lost when this player busted


func has_number(n: int) -> bool:
	for c in round_cards:
		if c.kind == Card.Kind.NUMBER and c.value == n:
			return true
	return false


func unique_numbers() -> Array[int]:
	var seen := {}
	var out: Array[int] = []
	for c in round_cards:
		if c.kind == Card.Kind.NUMBER and not seen.has(c.value):
			seen[c.value] = true
			out.append(c.value)
	out.sort()
	return out


func round_base() -> int:
	var total := 0
	for c in round_cards:
		if c.kind == Card.Kind.NUMBER or c.kind == Card.Kind.BONUS:
			total += c.value
	return total


func round_multiplier() -> int:
	for c in round_cards:
		if c.kind == Card.Kind.MULTIPLIER:
			return c.value
	return 1


## Points this round is worth if banked now:
## (numbers + bonuses) * multiplier + overdraw bonus.
func round_score() -> int:
	var s := round_base() * round_multiplier()
	if overdraw:
		s += Card.OVERDRAW_BONUS
	return s


func bust() -> void:
	## Lose everything gathered this round.
	lost = round_score()
	round_cards.clear()
	busted = true
	active = false
	parachute_held = false
	overdraw = false


func reset_round() -> void:
	round_cards.clear()
	banked = false
	busted = false
	active = true
	parachute_held = false
	overdraw = false
	lost = 0


func status_text() -> String:
	if busted:
		return "BUST"
	if banked:
		return "banked %d" % round_score()
	return "in play"
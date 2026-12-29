class_name Card
extends RefCounted
## A single card in the Overdraw deck. Pure data — no engine nodes, no side effects.
##
## Deck composition (94 cards):
##   79 number cards   — number N (1..12) appears in N copies; 0 appears once.
##                       A number card is worth its face value.
##   9 action cards    — 3x Anchor, 3x Squall, 3x Parachute.
##   6 modifier cards  — 2x +2, 1x +6, 1x +10 bonus, 2x double multiplier.

enum Kind { NUMBER, BONUS, MULTIPLIER, ANCHOR, SQUALL, PARACHUTE }

const MAX_NUMBER := 12
const OVERDRAW_COUNT := 7   ## unique numbers held to trigger the Overdraw bonus
const OVERDRAW_BONUS := 15  ## points awarded once per round for an Overdraw

var kind: Kind = Kind.NUMBER
var value: int = 0  ## NUMBER: 0..12 | BONUS: +2/+6/+10 | MULTIPLIER: 2 | actions: 0


static func number(n: int) -> Card:
	var c := Card.new()
	c.kind = Kind.NUMBER
	c.value = n
	return c


static func bonus(amount: int) -> Card:
	var c := Card.new()
	c.kind = Kind.BONUS
	c.value = amount
	return c


static func multiplier() -> Card:
	var c := Card.new()
	c.kind = Kind.MULTIPLIER
	c.value = 2
	return c


static func anchor() -> Card:
	var c := Card.new()
	c.kind = Kind.ANCHOR
	return c


static func squall() -> Card:
	var c := Card.new()
	c.kind = Kind.SQUALL
	return c


static func parachute() -> Card:
	var c := Card.new()
	c.kind = Kind.PARACHUTE
	return c


func is_number() -> bool:
	return kind == Kind.NUMBER


func is_action() -> bool:
	return kind == Kind.ANCHOR or kind == Kind.SQUALL or kind == Kind.PARACHUTE


func display_name() -> String:
	match kind:
		Kind.NUMBER:
			return str(value)
		Kind.BONUS:
			return "+%d" % value
		Kind.MULTIPLIER:
			return "x2"
		Kind.ANCHOR:
			return "Anchor"
		Kind.SQUALL:
			return "Squall"
		Kind.PARACHUTE:
			return "Parachute"
	return "?"


func _to_string() -> String:
	return display_name()
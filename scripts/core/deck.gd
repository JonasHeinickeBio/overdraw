class_name Deck
extends RefCounted
## The 94-card Overdraw deck. Pure data + shuffle/draw; no engine nodes.

const TOTAL_CARDS := 94

var _cards: Array[Card] = []


## Builds the full deck in a fixed order (deterministic before shuffle).
static func build() -> Deck:
	var d := Deck.new()
	for n in range(0, Card.MAX_NUMBER + 1):
		var copies := 1 if n == 0 else n
		for _i in range(copies):
			d._cards.append(Card.number(n))
	d._cards.append_array([Card.bonus(2), Card.bonus(2)])
	d._cards.append_array([Card.bonus(6), Card.bonus(10)])
	d._cards.append_array([Card.multiplier(), Card.multiplier()])
	d._cards.append_array([Card.anchor(), Card.anchor(), Card.anchor()])
	d._cards.append_array([Card.squall(), Card.squall(), Card.squall()])
	d._cards.append_array([Card.parachute(), Card.parachute(), Card.parachute()])
	assert(d._cards.size() == TOTAL_CARDS, "deck must hold %d cards" % TOTAL_CARDS)
	return d


func shuffle(rng: RandomNumberGenerator) -> void:
	# Fisher-Yates
	for i in range(_cards.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp := _cards[i]
		_cards[i] = _cards[j]
		_cards[j] = tmp


func draw() -> Card:
	assert(not is_empty(), "deck is empty")
	return _cards.pop_back()


func peek_top() -> Card:
	assert(not is_empty(), "deck is empty")
	return _cards[_cards.size() - 1]


func size() -> int:
	return _cards.size()


func is_empty() -> bool:
	return _cards.is_empty()


## How many copies of each number (0..12) are still in the deck.
## Used by the bot to estimate bust risk.
func remaining_number_counts() -> Dictionary:
	var counts := {}
	for n in range(0, Card.MAX_NUMBER + 1):
		counts[n] = 0
	for c in _cards:
		if c.is_number():
			counts[c.value] += 1
	return counts


## All cards still in the deck (read-only view for analysis/tests).
func cards() -> Array[Card]:
	return _cards.duplicate()
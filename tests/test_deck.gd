extends GutTest
## Deck tests — composition, seeded shuffle, draw order.
## Covers res://scripts/core/deck.gd (and the Card factories it builds with).
##
## Locked-down engine facts:
##   * 94 cards: 79 numbers (0 once, N in N copies for 1..12), 9 actions
##     (3x Anchor, 3x Squall, 3x Parachute), 6 modifiers (2x +2, 1x +6,
##     1x +10, 2x x2).
##   * shuffle(rng) is Fisher-Yates over the injected RNG, so the same seed
##     always yields the same order.
##   * draw() pops from the END of the internal _cards list, which is the
##     invariant tests/test_game_state.gd relies on to stack the deck.


# ---------------------------------------------------------------- helpers

func _built() -> Deck:
	return Deck.build()


func _counts_by_kind(d: Deck) -> Dictionary:
	var counts := {}
	for c in d.cards():
		var k := int(c.kind)
		counts[k] = int(counts.get(k, 0)) + 1
	return counts


func _bonus_counts(d: Deck) -> Dictionary:
	var counts := {}
	for c in d.cards():
		if c.kind == Card.Kind.BONUS:
			counts[c.value] = int(counts.get(c.value, 0)) + 1
	return counts


func _order(d: Deck) -> String:
	## The whole deck as one string, so two orders can be compared cheaply.
	var parts: Array[String] = []
	for c in d.cards():
		parts.append(c.display_name())
	return ",".join(parts)


func _shuffled(seed_val: int) -> Deck:
	var d := Deck.build()
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val
	d.shuffle(rng)
	return d


# ---------------------------------------------------------------- composition

func test_build_has_exactly_94_cards() -> void:
	var d := _built()
	assert_eq(d.size(), 94, "the deck must hold 94 cards")
	assert_eq(d.size(), Deck.TOTAL_CARDS, "TOTAL_CARDS must match what build() makes")
	assert_eq(d.cards().size(), 94, "cards() exposes every card")
	assert_false(d.is_empty(), "a fresh deck is never empty")


func test_number_copies_match_the_deck_spec() -> void:
	var counts := _built().remaining_number_counts()
	assert_eq(counts.size(), Card.MAX_NUMBER + 1, "one entry per face value 0..12")
	assert_eq(int(counts[0]), 1, "the zero is a single copy")
	for n in range(1, Card.MAX_NUMBER + 1):
		assert_eq(int(counts[n]), n, "number %d should appear %d times" % [n, n])


func test_number_cards_total_79_of_the_94() -> void:
	var counts := _built().remaining_number_counts()
	var total := 0
	for n in counts:
		total += int(counts[n])
	assert_eq(total, 79, "1 + (1+2+...+12) = 79 number cards")
	assert_eq(int(_counts_by_kind(_built()).get(Card.Kind.NUMBER, 0)), 79)


func test_action_card_counts() -> void:
	var kinds := _counts_by_kind(_built())
	assert_eq(int(kinds.get(Card.Kind.ANCHOR, 0)), 3, "3 Anchors")
	assert_eq(int(kinds.get(Card.Kind.SQUALL, 0)), 3, "3 Squalls")
	assert_eq(int(kinds.get(Card.Kind.PARACHUTE, 0)), 3, "3 Parachutes")
	var actions: int = int(kinds.get(Card.Kind.ANCHOR, 0))
	actions += int(kinds.get(Card.Kind.SQUALL, 0))
	actions += int(kinds.get(Card.Kind.PARACHUTE, 0))
	assert_eq(actions, 9, "9 action cards in total")


func test_modifier_card_counts() -> void:
	var kinds := _counts_by_kind(_built())
	assert_eq(int(kinds.get(Card.Kind.MULTIPLIER, 0)), 2, "2 double-multiplier cards")
	var bonuses := _bonus_counts(_built())
	assert_eq(int(bonuses.get(2, 0)), 2, "two +2 bonuses")
	assert_eq(int(bonuses.get(6, 0)), 1, "one +6 bonus")
	assert_eq(int(bonuses.get(10, 0)), 1, "one +10 bonus")
	assert_eq(int(kinds.get(Card.Kind.BONUS, 0)), 4, "4 bonus cards in total")


func test_composition_adds_up_to_the_whole_deck() -> void:
	var kinds := _counts_by_kind(_built())
	var summed := 0
	for k in kinds:
		summed += int(kinds[k])
	assert_eq(summed, 94, "79 numbers + 9 actions + 6 modifiers")


# ---------------------------------------------------------------- shuffle

func test_shuffle_is_reproducible_for_a_given_seed() -> void:
	assert_eq(_order(_shuffled(20261229)), _order(_shuffled(20261229)),
		"the same seed must produce the same card sequence")


func test_shuffle_reorders_the_fixed_build_order() -> void:
	# The unshuffled deck is grouped by kind; a shuffle must break that up.
	assert_ne(_order(_built()), _order(_shuffled(3)), "shuffling changes the order")


func test_different_seeds_produce_different_orders() -> void:
	assert_ne(_order(_shuffled(1)), _order(_shuffled(2)),
		"different seeds must not agree on the order")
	assert_ne(_order(_shuffled(42)), _order(_shuffled(43)))


func test_shuffle_keeps_the_deck_contents() -> void:
	var d := _shuffled(7)
	assert_eq(d.size(), 94, "shuffling neither adds nor loses cards")
	var counts := d.remaining_number_counts()
	assert_eq(int(counts[12]), 12, "all 12 twelves survived the shuffle")
	assert_eq(int(counts[1]), 1, "the single 1 survived the shuffle")


# ---------------------------------------------------------------- drawing

func test_drawing_every_card_empties_the_deck() -> void:
	var d := _shuffled(4242)
	var drawn := 0
	while not d.is_empty():
		d.draw()
		drawn += 1
	assert_eq(drawn, 94, "every card is dealt exactly once")
	assert_eq(d.size(), 0, "size() reaches 0 once the deck is exhausted")
	assert_true(d.is_empty(), "is_empty() agrees with size()")


func test_draw_pops_the_last_card_of_the_internal_list() -> void:
	# draw() is _cards.pop_back(): the LAST appended card is drawn FIRST.
	# Stacking a deterministic deck means appending in reverse of draw order.
	var d := Deck.build()
	var stacked: Array = [Card.number(3), Card.anchor(), Card.bonus(6)]
	d._cards.clear()
	for c in stacked:
		d._cards.append(c)
	assert_eq(d.size(), 3)
	assert_same(d.peek_top(), stacked[2], "peek_top() looks at the end draw() pops from")
	assert_same(d.draw(), stacked[2], "the last appended card comes off first")
	assert_same(d.draw(), stacked[1])
	assert_same(d.draw(), stacked[0])
	assert_true(d.is_empty(), "the deck is empty after three draws")


func test_remaining_number_counts_ignores_actions_and_modifiers() -> void:
	var d := Deck.build()
	d._cards.clear()
	var mixed: Array = [Card.number(4), Card.number(4), Card.bonus(10),
		Card.multiplier(), Card.anchor(), Card.squall(), Card.parachute()]
	for c in mixed:
		d._cards.append(c)
	var counts := d.remaining_number_counts()
	assert_eq(int(counts[4]), 2, "only number cards are counted")
	assert_eq(int(counts[10]), 0, "the +10 bonus is not the number 10")
	var total := 0
	for n in counts:
		total += int(counts[n])
	assert_eq(total, 2, "7 cards in the deck, 2 of them numbers")

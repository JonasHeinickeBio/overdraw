extends GutTest
## Round scoring tests at PlayerState level — no GameState needed.
## Covers res://scripts/core/player.gd.
##
## Score rule: (numbers + bonuses) * multiplier, then +15 once per round when
## the Overdraw flag is set.  The multiplier caps at x2 and the Overdraw bonus
## is applied AFTER the multiplication.


# ---------------------------------------------------------------- helpers

func _hand(cards: Array) -> PlayerState:
	## A player whose round row is exactly `cards` (an Array of Card), in order.
	## The parameter is deliberately untyped: an untyped array literal such as
	## `[Card.number(2)]` is an `Array`, and Godot refuses to pass that where an
	## `Array[Card]` is declared.  append() onto the typed row checks each Card.
	var p := PlayerState.new()
	p.name = "Scorer"
	for c in cards:
		p.round_cards.append(c)
	return p


func _one_to_seven() -> Array:
	## The seven unique numbers 1..7 = 28 points, the minimum Overdraw row.
	var out: Array = []
	for n in range(1, Card.OVERDRAW_COUNT + 1):
		out.append(Card.number(n))
	return out


# ---------------------------------------------------------------- base score

func test_round_base_sums_numbers_and_bonuses_only() -> void:
	var cards: Array = [Card.number(2), Card.number(5), Card.number(8),
		Card.number(11), Card.bonus(6)]
	var p := _hand(cards)
	assert_eq(p.round_base(), 32, "2+5+8+11+6")
	assert_eq(p.round_multiplier(), 1, "no multiplier card held")
	assert_eq(p.round_score(), 32, "no multiplier, no Overdraw: score == base")


func test_round_base_ignores_multiplier_and_action_cards() -> void:
	var cards: Array = [Card.number(4), Card.number(5), Card.multiplier(),
		Card.anchor(), Card.squall(), Card.parachute()]
	var p := _hand(cards)
	assert_eq(p.round_base(), 9, "only the two numbers count toward the base")


func test_empty_hand_scores_zero() -> void:
	var p := _hand([])
	assert_eq(p.round_base(), 0)
	assert_eq(p.round_multiplier(), 1, "the multiplier defaults to 1, not 0")
	assert_eq(p.round_score(), 0)


# ---------------------------------------------------------------- multiplier

func test_multiplier_doubles_numbers_and_bonuses() -> void:
	var cards: Array = [Card.number(2), Card.number(5), Card.number(8),
		Card.number(11), Card.bonus(6), Card.multiplier()]
	var p := _hand(cards)
	assert_eq(p.round_base(), 32)
	assert_eq(p.round_multiplier(), 2, "the x2 card reports its value")
	assert_eq(p.round_score(), 64, "32 * 2")


func test_duplicate_multiplier_cards_still_double_only_once() -> void:
	var cards: Array = [Card.number(2), Card.number(5), Card.multiplier(),
		Card.multiplier()]
	var p := _hand(cards)
	assert_eq(p.round_multiplier(), 2, "two x2 cards are still x2, never x4")
	assert_eq(p.round_score(), 14, "(2+5) * 2")


# ---------------------------------------------------------------- overdraw

func test_seven_unique_numbers_is_the_overdraw_threshold() -> void:
	var p := _hand(_one_to_seven())
	assert_eq(p.unique_numbers().size(), Card.OVERDRAW_COUNT)
	assert_eq(p.round_base(), 28, "1+2+...+7")
	assert_eq(p.round_score(), 28, "the flag, not the card count, awards the bonus")
	p.overdraw = true
	assert_eq(p.round_score(), 28 + Card.OVERDRAW_BONUS, "28 + 15")
	assert_eq(p.round_score(), 43)


func test_overdraw_bonus_is_added_after_the_multiplier() -> void:
	var cards: Array = _one_to_seven()
	cards.append(Card.multiplier())
	var p := _hand(cards)
	p.overdraw = true
	assert_eq(p.round_base(), 28)
	assert_eq(p.round_score(), 56 + Card.OVERDRAW_BONUS, "(28 * 2) + 15, not (28+15)*2")
	assert_eq(p.round_score(), 71)


func test_overdraw_bonus_is_awarded_once_per_round() -> void:
	# Eight unique numbers: the +15 is a one-off, not per excess number.
	var cards: Array = _one_to_seven()
	cards.append(Card.number(8))
	var p := _hand(cards)
	p.overdraw = true
	assert_eq(p.round_base(), 36, "1+2+...+8")
	assert_eq(p.round_score(), 36 + Card.OVERDRAW_BONUS, "one +15 only")
	assert_eq(p.round_score(), 51)


# ---------------------------------------------------------------- busting

func test_bust_records_the_round_score_as_lost() -> void:
	var cards: Array = [Card.number(3), Card.number(7), Card.bonus(2),
		Card.multiplier()]
	var p := _hand(cards)
	assert_eq(p.round_score(), 24, "(3+7+2) * 2")
	p.bust()
	assert_eq(p.lost, 24, "lost is the round score at bust time")


func test_bust_clears_the_round_row_and_flags() -> void:
	var cards: Array = _one_to_seven()
	var p := _hand(cards)
	p.overdraw = true
	p.parachute_held = true
	p.bust()
	assert_eq(p.round_cards.size(), 0, "a busted row is emptied")
	assert_true(p.busted)
	assert_false(p.active, "a busted player cannot act again this round")
	assert_false(p.overdraw)
	assert_false(p.parachute_held, "an unspent Parachute is lost with the bust")
	assert_eq(p.lost, 43, "the Overdraw bonus counts among the lost points")
	assert_eq(p.round_score(), 0, "nothing left to bank")


func test_bust_with_an_empty_row_loses_nothing() -> void:
	var p := _hand([])
	p.bust()
	assert_eq(p.lost, 0)
	assert_true(p.busted)
	assert_eq(p.round_cards.size(), 0)


# ---------------------------------------------------------------- reset

func test_reset_round_clears_everything_round_related() -> void:
	var cards: Array = [Card.number(4), Card.number(9), Card.bonus(10),
		Card.anchor()]
	var p := _hand(cards)
	p.overdraw = true
	p.parachute_held = true
	p.banked = true
	p.busted = false
	p.active = false
	p.lost = 42
	p.reset_round()
	assert_eq(p.round_cards.size(), 0, "the row is empty for the next round")
	assert_false(p.banked)
	assert_false(p.busted)
	assert_true(p.active, "players are back in play")
	assert_false(p.parachute_held, "the Parachute does not survive the round")
	assert_false(p.overdraw)
	assert_eq(p.lost, 0)


func test_reset_round_keeps_the_cumulative_total() -> void:
	var p := _hand([Card.number(9)])
	p.total_score = 137
	p.reset_round()
	assert_eq(p.total_score, 137, "total_score is the whole game, not one round")
	assert_eq(p.name, "Scorer", "identity survives the reset")


# ---------------------------------------------------------------- row queries

func test_has_number_reads_the_row() -> void:
	var cards: Array = [Card.number(5), Card.bonus(10), Card.number(0)]
	var p := _hand(cards)
	assert_true(p.has_number(5))
	assert_true(p.has_number(0), "zero is a real number card")
	assert_false(p.has_number(10), "the +10 bonus is not the number 10")
	assert_false(p.has_number(12))


func test_unique_numbers_dedupes_and_sorts() -> void:
	# Duplicates cannot be dealt to one row in a legal game, but the helper
	# must still report each face value once for the bust math.
	var cards: Array = [Card.number(9), Card.number(3), Card.bonus(2),
		Card.number(9), Card.number(11)]
	var p := _hand(cards)
	assert_eq(str(p.unique_numbers()), "[3, 9, 11]", "sorted, one entry per value")
	assert_eq(p.round_base(), 9 + 3 + 2 + 9 + 11, "the duplicate still scores")


func test_status_text_reports_the_round_state() -> void:
	var p := _hand([Card.number(6), Card.number(7)])
	assert_eq(p.status_text(), "in play")
	p.banked = true
	assert_eq(p.status_text(), "banked 13")
	p.busted = true
	assert_eq(p.status_text(), "BUST", "a bust outranks the banked label")

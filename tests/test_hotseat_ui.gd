extends GutTest
## Pure-logic tests for the hotseat seat model of `scripts/ui/main.gd`: the names
## a table gets, and which of those seats the UI then hands to the AI.
##
## Both frontends and the pass-and-play READY gate key off the "Bot" name prefix
## (AGENTS.md, Key Facts), so a name that drifts silently turns a human seat into
## a bot one, or stalls the table. `seat_names` and `bot_named` are the only place
## that spelling is produced and read, and neither needs a scene tree, so this
## runs under GUT while `scripts/tools/ui_smoke.gd` covers the handlers.

const UI := preload("res://scripts/ui/main.gd")


func test_one_human_keeps_the_single_player_spelling() -> void:
	assert_eq(",".join(UI.seat_names(3, 1)), "You,Bot 1,Bot 2",
		"one human seat is 'You' and the rest are bots")
	assert_eq(",".join(UI.seat_names(8, 1)),
		"You,Bot 1,Bot 2,Bot 3,Bot 4,Bot 5,Bot 6,Bot 7",
		"bots are numbered from 1, not by seat index (the CLI's `new` spelling)")


func test_hotseat_names_the_human_seats_in_order() -> void:
	assert_eq(",".join(UI.seat_names(4, 2)), "Player 1,Player 2,Bot 1,Bot 2",
		"humans take the first seats in order, bots fill what is left")
	assert_eq(",".join(UI.seat_names(2, 2)), "Player 1,Player 2",
		"a table full of humans needs no bots at all")


func test_human_count_is_clamped_to_the_table() -> void:
	assert_eq(",".join(UI.seat_names(2, 4)), "Player 1,Player 2",
		"asking for 4 humans at a 2-seat table is clamped to its seats")
	assert_eq(",".join(UI.seat_names(5, 0)), "You,Bot 1,Bot 2,Bot 3,Bot 4",
		"asking for none is the single-human default")


func test_exactly_the_filled_seats_are_bot_named() -> void:
	for total in range(2, 9):
		for humans in range(1, total + 1):
			var names: Array[String] = UI.seat_names(total, humans)
			assert_eq(names.size(), total, "one name per seat")
			for i in range(total):
				var is_bot: bool = UI.bot_named(names[i])
				assert_eq(is_bot, i >= humans,
					"seat %d of %d with %d human(s) is %s ('%s')" % [
						i, total, humans, "a bot" if is_bot else "a human", names[i]])

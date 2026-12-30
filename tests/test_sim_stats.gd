extends GutTest
## Tests for the machine-readable per-game stats export of the `sim` command.
##
## The CLI's `sim <games> <bots> [seed] [csv|jsonl]` prints the same human
## summary as before and then, only when a format is given, a tail of one line
## per game: a csv table (`seed,winner,rounds,score_0,...`) or a jsonl object
## stream.  The whole feature lives in res://scripts/cli/cli_session.gd behind static
## helpers (`_run_sim_game`, `_sim_stats_row`, `_count_round_outcome`,
## `_export_block`) that are pure functions of a GameState, so these tests drive
## the real play + capture + formatting code without a running CLI session.
##
## Seeded games only (never seed 0, which the engine reseeds from the clock), so
## every expectation below is reproducible.

const Session := preload("res://scripts/cli/cli_session.gd")

const JSONL_KEYS := ["seed", "winner", "rounds", "scores", "busts", "overdraws"]


# ---------------------------------------------------------------- helpers

func _fresh_game(bots: int, seed_val: int) -> GameState:
	## A started bot game on a fixed non-zero seed (same names as `sim` uses).
	var names: Array[String] = []
	for i in range(bots):
		names.append("Bot %d" % (i + 1))
	var s := GameState.new()
	s.start_game(names, seed_val)
	return s


func _rows(games: int, bots: int, base: int) -> Array:
	## The per-game stat rows a `sim games bots <base..>` run would export.
	var rows: Array = []
	for g in range(games):
		rows.append(Session._run_sim_game(_fresh_game(bots, base + g), base + g))
	return rows


# ---------------------------------------------------------------- capture

func test_count_round_outcome_tallies_flags_and_accumulates() -> void:
	## A round where seat 0 busted and seat 1 overdrove; busted and overdraw are
	## mutually exclusive (bust() clears overdraw), matching the engine.
	var s := _fresh_game(2, 11)
	s.players[0].busted = true
	s.players[0].overdraw = false
	s.players[1].busted = false
	s.players[1].overdraw = true
	var busts := [0, 0]
	var ods := [0, 0]
	Session._count_round_outcome(s, busts, ods)
	assert_eq(busts, [1, 0], "the busted seat is counted")
	assert_eq(ods, [0, 1], "the overdraw seat is counted")
	Session._count_round_outcome(s, busts, ods)  # called once per round
	assert_eq(busts, [2, 0], "tallies accumulate across rounds")
	assert_eq(ods, [0, 2], "tallies accumulate across rounds")


func test_run_sim_game_row_matches_the_engine_after_play() -> void:
	## The row a game produces lines up with the finished GameState: winner,
	## round count, and each seat's final total score.
	var s := _fresh_game(3, 7)
	var row: Dictionary = Session._run_sim_game(s, 7)
	assert_eq(s.phase, GameState.Phase.GAME_OVER, "the seeded game finished")
	assert_eq(int(row["seed"]), 7, "the row records its seed")
	assert_eq(int(row["winner"]), s.winner, "winner matches the engine")
	assert_eq(int(row["rounds"]), s.round_number, "rounds matches the engine")
	for i in range(3):
		assert_eq(int(row["scores"][i]), s.players[i].total_score,
			"seat %d score matches the engine total" % i)
	assert_eq(row["busts"].size(), 3)
	assert_eq(row["overdraws"].size(), 3)
	assert_gte(int(row["rounds"]), 1)
	for i in range(3):
		assert_gte(int(row["scores"][i]), GameState.TARGET_SCORE if i == s.winner else 0)


# ---------------------------------------------------------------- csv export

func test_csv_export_is_header_plus_one_row_per_game() -> void:
	var rows := _rows(3, 3, 7)
	var lines: PackedStringArray = Session._export_block("csv", rows, 3)
	assert_eq(lines.size(), 1 + rows.size(), "a header line then one row per game")
	assert_eq(lines[0], "seed,winner,rounds,score_0,score_1,score_2",
		"the header is the documented column list")


func test_csv_header_scales_with_seat_count() -> void:
	assert_eq(Session._csv_header(2), "seed,winner,rounds,score_0,score_1")
	assert_eq(Session._csv_header(4), "seed,winner,rounds,score_0,score_1,score_2,score_3")


func test_csv_rows_have_one_integer_per_column() -> void:
	var lines: PackedStringArray = Session._export_block("csv", _rows(4, 3, 7), 3)
	for i in range(4):
		var cols: PackedStringArray = lines[i + 1].split(",")
		assert_eq(cols.size(), 6, "seed,winner,rounds + 3 seat scores")
		for c in cols:
			assert_true(c.is_valid_int(), "csv cell '%s' is a bare integer" % c)


# ---------------------------------------------------------------- jsonl export

func test_jsonl_export_has_no_header_and_parses_per_line() -> void:
	var lines: PackedStringArray = Session._export_block("jsonl", _rows(3, 3, 7), 3)
	assert_eq(lines.size(), 3, "jsonl is one object per game, no header line")
	for line in lines:
		assert_false("\n" in line, "each jsonl record is a single compact line")
		var parsed = JSON.parse_string(line)
		assert_true(parsed is Dictionary, "each line parses to a JSON object")
		for key in JSONL_KEYS:
			assert_true(parsed.has(key), "jsonl object has key '%s'" % key)
		assert_eq(parsed["scores"].size(), 3, "scores array has one entry per seat")
		assert_eq(parsed["busts"].size(), 3)
		assert_eq(parsed["overdraws"].size(), 3)


# ---------------------------------------------------------------- determinism

func test_same_seed_gives_byte_identical_csv_and_jsonl() -> void:
	## The determinism contract: same seed + same shape, twice, exports the exact
	## same bytes (this is what makes the csv usable for CI trend tracking).
	var a := _rows(5, 3, 42)
	var b := _rows(5, 3, 42)
	assert_eq("\n".join(Session._export_block("csv", a, 3)),
		"\n".join(Session._export_block("csv", b, 3)), "csv reruns are identical")
	assert_eq("\n".join(Session._export_block("jsonl", a, 3)),
		"\n".join(Session._export_block("jsonl", b, 3)), "jsonl reruns are identical")


func test_different_seeds_are_not_identical() -> void:
	## A guard against a hidden constant: two different bases must diverge
	## somewhere, proving the export is actually tracking the deals.
	var x := "\n".join(Session._export_block("csv", _rows(6, 3, 100), 3))
	var y := "\n".join(Session._export_block("csv", _rows(6, 3, 200), 3))
	assert_ne(x, y, "different seeds produce different stats")


# ---------------------------------------------------------------- argument handling

func test_split_words_keeps_the_export_flag_as_its_own_argument() -> void:
	## The REPL hands `_cmd_sim` this directly, so the flag must land in parts[4].
	assert_eq(Session.split_words("sim 5 3 7 csv"),
		PackedStringArray(["sim", "5", "3", "7", "csv"]))
	assert_eq(Session.split_words("sim 5 3 7 jsonl"),
		PackedStringArray(["sim", "5", "3", "7", "jsonl"]))
	assert_eq(Session.split_words("sim 5 3"),
		PackedStringArray(["sim", "5", "3"]), "no flag: still only three parts")

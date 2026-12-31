extends GutTest
## The menu's remembered settings (`scripts/ui/main.gd`, `SETTINGS_PATH`).
##
## What the menu was set to last time is what it shows this time: seats, humans, seed,
## the Sound switch and the Colorblind switch, in one ConfigFile. The behaviour worth
## pinning down is not that a value survives a write and a read — that is `ConfigFile`'s
## own test — but the three promises this layer makes on top of it:
##
##   1. a first run is unchanged by any of this: the defaults are the ones the menu has
##      always shipped with, and loading writes nothing;
##   2. a file that is missing, corrupt, hand-edited into nonsense, out of range, or of
##      the wrong type falls back instead of failing — and, because `tools/check.sh`
##      fails on any engine ERROR line, quietly: `ConfigFile.load` prints its own error
##      for an unparseable value, so the file is shape-checked before it is parsed;
##   3. the file holds the menu and nothing else. No game state, no engine state, no
##      second source of truth for a rule.
##
## `scripts/tools/ui_smoke.gd` drives all of this through the real menu as a player
## would; these tests isolate the load/save pair so a failure names the half it came
## from. Both use a scratch path (`settings_path` is set before the scene enters the
## tree), so neither reads nor overwrites the file of whoever runs them.

const SCRATCH_NAME := "test_ui_settings.cfg"
const SCRATCH_SETTINGS := "user://" + SCRATCH_NAME
const SHIPPED_PLAYERS := 3   ## the seat count `_build_menu_body` builds the spinner with
const SHIPPED_SEED := 0      ## 0 = seed from the clock
const SEED := 42             ## any fixed seed: these tests never read the cards

var _ui
var _old_size := Vector2.ZERO


func before_each() -> void:
	# The window is sized because `_ui` builds a full Control tree that GUT lays out in
	# the real Window; the default 64x64 headless size is enough here (no test clicks),
	# but a laid-out UI is what `refresh()` writes to, and this matches
	# `test_ui_picking.gd` rather than inventing a second way to host the scene.
	_old_size = get_tree().root.size
	get_tree().root.size = Vector2(1280, 720)
	_remove_scratch()
	_ui = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	# Between instantiate and add_child: `_ready()` is where the UI reads the file, and
	# by then it had better be reading this one.
	_ui.settings_path = SCRATCH_SETTINGS
	get_tree().root.add_child(_ui)


func after_each() -> void:
	# Same shape as `test_ui_picking.gd`: `_ui` owns a Timer, and `bots_check` is a node
	# main.gd deliberately never parents, so each test would otherwise report an orphan.
	if is_instance_valid(_ui.bots_check):
		_ui.bots_check.free()
	_ui.free()
	get_tree().root.size = _old_size
	_remove_scratch()


func test_first_run_shows_the_shipped_defaults() -> void:
	## The whole point of the fallback path: with nothing on disk, the menu is the menu
	## that has always shipped. If these four numbers ever move, the defaults moved and
	## a first run is a different game than the one the README describes.
	assert_false(FileAccess.file_exists(SCRATCH_SETTINGS),
		"the test starts from no settings file at all")
	assert_eq(int(_ui.players_spin.value), SHIPPED_PLAYERS, "seats")
	assert_eq(_ui.humans_option.selected, 0, "one human, the rest bots")
	assert_eq(int(_ui.seed_spin.value), SHIPPED_SEED, "seed from the clock")
	assert_false(_ui.sound_toggle.button_pressed, "sound off")
	assert_false(_ui.colorblind_toggle.button_pressed, "the shipped card faces")
	assert_false(_ui.colorblind, "and the palette in use is the one that ships")
	assert_false(_ui.bots_check.button_pressed, "the retired fill-with-bots switch is released")


func test_start_writes_the_five_menu_values() -> void:
	## START is the moment the UI takes the player at their word, and it is the only
	## thing that writes.
	_ui.players_spin.value = 5
	_ui.humans_option.select(2)
	_ui.seed_spin.value = 777
	_ui.colorblind_toggle.button_pressed = true
	_ui._on_start()
	assert_true(FileAccess.file_exists(SCRATCH_SETTINGS), "START wrote the file")
	var cfg := _read_scratch()
	if cfg == null:
		return
	assert_eq(int(cfg.get_value("menu", "players", 0)), 5, "the seat count was remembered")
	assert_eq(int(cfg.get_value("menu", "humans", 0)), 3,
		"the human count is stored as a count, not an option index")
	assert_eq(int(cfg.get_value("menu", "seed", 0)), 777, "the seed was remembered")
	assert_eq(int(cfg.get_value("menu", "sound", 0)), 0, "sound off is remembered as off")
	assert_eq(int(cfg.get_value("menu", "colorblind", 0)), 1,
		"and colorblind on is remembered as on")


func test_the_file_holds_the_menu_and_nothing_else() -> void:
	## Play a game after START and the file is still five keys in one section. A settings
	## file that grew a `state` section would be a second place the engine's rules live,
	## which is the thing `AGENTS.md` says this UI must never become.
	_ui.seed_spin.value = SEED
	_ui._on_start()
	_ui._on_hit()
	_ui._on_stay()
	var cfg := _read_scratch()
	if cfg == null:
		return
	assert_eq(cfg.get_sections(), PackedStringArray(["menu"]),
		"one section, the menu's (got %s)" % [cfg.get_sections()])
	var keys: Array[String] = []
	for k in cfg.get_section_keys("menu"):
		keys.append(str(k))
	keys.sort()
	assert_eq(",".join(keys), "colorblind,humans,players,seed,sound",
		"the five controls and nothing else (got %s)" % ", ".join(keys))


func test_loading_puts_remembered_values_in_the_controls() -> void:
	## Values have to arrive from the file, not from wherever the controls started, so
	## the controls are moved first and the file is written behind the UI's back — which
	## is exactly what a previous run leaves on disk.
	_write_scratch("; Engine configuration file.\n[menu]\n\nplayers=6\nhumans=4\n"
		+ "seed=1234\nsound=true\ncolorblind=true\n")
	_ui.players_spin.value = 2
	_ui.humans_option.select(0)
	_ui.seed_spin.value = 0
	_ui._load_menu_settings()
	assert_eq(int(_ui.players_spin.value), 6, "seats came from the file")
	assert_eq(_ui.humans_option.selected, 3, "the count became its option index")
	assert_eq(int(_ui.seed_spin.value), 1234, "the seed came from the file")
	assert_true(_ui.sound_toggle.button_pressed, "the switch came from the file")
	assert_true(_ui.colorblind_toggle.button_pressed, "and so did the palette switch")


func test_a_missing_file_changes_nothing_and_creates_nothing() -> void:
	_ui.players_spin.value = 7
	_ui._load_menu_settings()
	assert_eq(int(_ui.players_spin.value), 7, "no file is not a reason to reset the menu")
	assert_false(FileAccess.file_exists(SCRATCH_SETTINGS), "and reading does not write")


func test_a_corrupt_file_leaves_the_menu_alone() -> void:
	## Not a settings file: truncated, or somebody's HTML. The UI reads it as absence.
	_write_scratch("not a settings file at all {{{ \"unterminated")
	_ui._load_menu_settings()
	assert_eq(int(_ui.players_spin.value), SHIPPED_PLAYERS, "seats unmoved")
	assert_eq(_ui.humans_option.selected, 0, "humans unmoved")
	assert_eq(int(_ui.seed_spin.value), SHIPPED_SEED, "seed unmoved")


func test_an_unreadable_value_refuses_the_whole_file() -> void:
	## The case the pre-parse shape check exists for. `ConfigFile.load` answers a bare
	## `seed=nine` with `ERROR: ConfigFile parse error ...` on stderr — which
	## `tools/check.sh` treats as a failed GUI run — so a value the parser cannot read
	## means the file is not trusted at all, and no engine error is printed. Silent
	## here, loud at the gate: stage 5 greps this very test's stderr.
	_write_scratch("; Engine configuration file.\n[menu]\n\nplayers=6\nseed=nine\n")
	_ui._load_menu_settings()
	assert_eq(int(_ui.players_spin.value), SHIPPED_PLAYERS,
		"a file with one unparseable value applies none of it")
	assert_eq(int(_ui.seed_spin.value), SHIPPED_SEED, "and the bad seed is not a seed")


func test_a_second_boot_reads_the_file_back() -> void:
	## The half of the promise that a call to `_load_menu_settings()` cannot make: that
	## it is `_ready()` which reads, so the next run opens on what the last one chose
	## and nobody had to press anything first. This is also the only check that goes
	## red if the boot-time read is dropped — with no file, a control that was never
	## loaded shows exactly the same value as one loaded from an empty file.
	_ui.players_spin.value = 6
	_ui.seed_spin.value = 4242
	_ui.humans_option.select(1)
	_ui.sound_toggle.button_pressed = true
	_ui.colorblind_toggle.button_pressed = true
	_ui._on_start()  # START is the moment the menu is meant to be written
	var second = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	second.settings_path = SCRATCH_SETTINGS
	get_tree().root.add_child(second)  # `_ready()` runs here: that read is the subject
	assert_eq(int(second.players_spin.value), 6, "a fresh boot reads the seats back")
	assert_eq(int(second.seed_spin.value), 4242, "and the seed it was given")
	assert_eq(second.humans_option.selected, 1, "and the humans option")
	assert_false(second.table_root.visible, "and still shows the menu, not a game")
	assert_true(second.sound_toggle.button_pressed, "and the remembered switch")
	assert_false(second.sound.muted, "told to the helper, not just drawn on the control")
	assert_true(second.colorblind_toggle.button_pressed, "and the palette switch")
	assert_true(second.colorblind, "told to the palette, not just drawn on the control")
	if is_instance_valid(second.bots_check):
		second.bots_check.free()  # the retired control is never parented
	second.free()


func test_a_file_that_names_only_some_keys_applies_those() -> void:
	## The asymmetry the fallback wording has to keep straight: a key the file does not
	## carry is the only reason a control is left alone, and a key it does carry is
	## applied even when its neighbours are missing. A file with nothing but six seats
	## is still a file that asked for six seats.
	_ui.seed_spin.value = 555
	_ui.humans_option.select(2)
	_write_scratch("[menu]\n\nplayers=6\n")
	_ui._load_menu_settings()
	assert_eq(int(_ui.players_spin.value), 6, "the one key it carries is applied")
	assert_eq(int(_ui.seed_spin.value), 555, "and the keys it omits keep what they had")
	assert_eq(_ui.humans_option.selected, 2, "including the humans index")


func test_out_of_range_values_clamp_to_the_controls() -> void:
	## A remembered 99 seats is a hand edit, not a crash: a `SpinBox` clamps its own
	## value, and the human count is turned into an option index and clamped by hand
	## because `OptionButton.select()` out of range is an engine error, not a no-op.
	_write_scratch("[menu]\n\nplayers=99\nhumans=42\nseed=99999999\n")
	_ui._load_menu_settings()
	assert_eq(int(_ui.players_spin.value), 8, "seats clamped to the seat limit")
	assert_eq(_ui.humans_option.selected, 3, "humans clamped to the last option")
	assert_eq(int(_ui.seed_spin.value), 999999, "the seed clamped to its own range")


func test_values_of_the_wrong_type_are_no_values() -> void:
	## These parse — a quoted string is valid ConfigFile syntax — so the type test in
	## `_remembered_int` and `_remembered_bool` is what stands between a hand edit and a
	## runtime error: `players_spin.value = "abc"` is not a thing a SpinBox accepts.
	_write_scratch('[menu]\n\nplayers="abc"\nseed="seven"\nsound="yes"\ncolorblind="always"\n')
	_ui._load_menu_settings()
	assert_eq(int(_ui.players_spin.value), SHIPPED_PLAYERS, "a word is not a seat count")
	assert_eq(int(_ui.seed_spin.value), SHIPPED_SEED, "a word is not a seed")
	assert_false(_ui.sound_toggle.button_pressed, "a word is not a switch")
	assert_false(_ui.colorblind_toggle.button_pressed, "neither is a word for the palette")
	assert_false(_ui.colorblind, "and the palette stays on the faces that ship")


func test_an_int_is_not_a_switch() -> void:
	## The boolean edge of the same rule, and the one a hand edit is most likely to hit:
	## `colorblind=1` reads back as an int, `sound=0` as an int, and neither is a `bool`,
	## so `_remembered_bool` answers with the fallback rather than guessing that 1 means
	## yes. Both spellings of an actual value still work, or the file this UI writes
	## itself would stop loading.
	_write_scratch("[menu]\n\nsound=1\ncolorblind=1\n")
	_ui._load_menu_settings()
	assert_false(_ui.sound_toggle.button_pressed, "1 is not true")
	assert_false(_ui.colorblind_toggle.button_pressed, "and not for the palette either")
	_write_scratch("[menu]\n\nsound=false\ncolorblind=false\n")
	_ui._load_menu_settings()
	assert_false(_ui.sound_toggle.button_pressed, "false is false")
	assert_false(_ui.colorblind_toggle.button_pressed, "and so is the palette's")
	_write_scratch("[menu]\n\nsound=true\ncolorblind=true\n")
	_ui._load_menu_settings()
	assert_true(_ui.sound_toggle.button_pressed, "the two words `save()` writes do load")
	assert_true(_ui.colorblind_toggle.button_pressed, "both of them")
	assert_true(_ui.colorblind, "and the switch that came from the file told the palette")


func test_the_smallest_int_is_not_the_largest_option() -> void:
	## The off-by-one that only a signed 64-bit int can do. `humans` is stored as a count
	## and turned into an option index by subtracting one, so a hand-edited INT64_MIN
	## wraps to INT64_MAX on the way and, clamped after the subtraction, lands on the
	## *last* option: a file asking for the fewest humans opens four. The clamp has to
	## happen while the value is still a count.
	_write_scratch("[menu]\n\nhumans=-9223372036854775808\n")
	_ui.humans_option.select(2)
	_ui._load_menu_settings()
	assert_eq(_ui.humans_option.selected, 0,
		"a count below one is one human, the first option")


func test_a_huge_float_clamps_up_instead_of_wrapping_down() -> void:
	## `int()` of a float outside the 64-bit range is INT64_MIN, which the SpinBox then
	## clamps to its *minimum*: `players=1e30`, a file asking for more seats than exist,
	## would open the game at two. Not a crash, so nothing else notices — which is why
	## the conversion is clamped before the control sees it.
	_write_scratch("[menu]\n\nplayers=1e30\nseed=1e30\n")
	_ui._load_menu_settings()
	assert_eq(int(_ui.players_spin.value), 8, "a huge seat count clamps to the limit")
	assert_eq(int(_ui.seed_spin.value), 999999, "and a huge seed to its own")


func test_a_number_that_is_not_a_number_is_no_value() -> void:
	## There is no spelling of `nan` or `inf` that gets here: `is_valid_float()` is false
	## for both words on 4.8 (measured), so the shape check refuses the file outright,
	## exactly as it does for `seed=nine`. The way a non-number does arrive is a float
	## whose exponent overflows the type — `1e309` parses as +inf — and `int()` of that
	## is INT64_MIN. Without the finiteness test the seed would become the largest
	## negative number rather than no seed at all.
	_write_scratch("[menu]\n\nseed=1e309\n")
	_ui.seed_spin.value = 555
	_ui._load_menu_settings()
	assert_eq(int(_ui.seed_spin.value), 555,
		"an overflowing exponent is not a seed, and leaves the field where it was")
	_write_scratch("[menu]\n\nplayers=6\nseed=nine\n")
	_ui._load_menu_settings()
	assert_eq(int(_ui.players_spin.value), SHIPPED_PLAYERS,
		"and a word where a number belongs still refuses the whole file")


func test_a_string_that_never_ends_is_no_file() -> void:
	## The one quoted value the shape check must refuse rather than pass on: a closing
	## quote escaped by the backslash in front of it makes the string run past the end of
	## the line, and `ConfigFile.parse` prints `ERROR: ConfigFile parse error ...` for
	## that before returning (`rc = 43`, measured). A later error check cannot unprint
	## it, and `tools/check.sh` fails the stage on the line. A *legitimate* escaped
	## backslash stays a readable file: it is the odd run of them directly before the
	## quote that eats it.
	_write_scratch("[menu]\n\nplayers=6\nseed=\"abc\\\"\n")  # seed="abc\"
	_ui._load_menu_settings()
	assert_eq(int(_ui.players_spin.value), SHIPPED_PLAYERS,
		"the unterminated string costs the whole file its authority")
	_write_scratch("[menu]\n\nplayers=6\nseed=\"ab\\\\c\"\n")  # seed="ab\\c"
	_ui._load_menu_settings()
	assert_eq(int(_ui.players_spin.value), 6,
		"but a quoted value ending in an even run of backslashes is still a file")


func test_a_remembered_sound_on_reaches_the_helper() -> void:
	## The switch and the helper it configures must not be able to disagree: loading
	## routes through `_on_sound_toggled`, the same handler a press goes to.
	assert_true(_ui.sound.muted, "the helper starts muted")
	_write_scratch("[menu]\n\nsound=true\n")
	_ui._load_menu_settings()
	assert_true(_ui.sound_toggle.button_pressed, "the switch shows what was remembered")
	assert_false(_ui.sound.muted, "and the helper was told")


func test_a_remembered_sound_off_leaves_the_helper_muted() -> void:
	## The other direction, and the case where the switch is already where the file
	## says it should be: nothing is re-toggled, so nothing unmutes by accident.
	_write_scratch("[menu]\n\nsound=false\n")
	_ui._load_menu_settings()
	assert_false(_ui.sound_toggle.button_pressed, "the switch stays off")
	assert_true(_ui.sound.muted, "and the helper stays muted")


func _read_scratch() -> ConfigFile:
	var cfg := ConfigFile.new()
	var err := cfg.load(SCRATCH_SETTINGS)
	assert_eq(err, OK, "the scratch settings file is readable")
	return null if err != OK else cfg


func _write_scratch(text: String) -> void:
	var f := FileAccess.open(SCRATCH_SETTINGS, FileAccess.WRITE)
	assert_not_null(f, "the test could write its scratch settings file")
	if f != null:
		f.store_string(text)
		f.close()


func _remove_scratch() -> void:
	var dir := DirAccess.open("user://")
	if dir != null and dir.file_exists(SCRATCH_NAME):
		dir.remove(SCRATCH_NAME)

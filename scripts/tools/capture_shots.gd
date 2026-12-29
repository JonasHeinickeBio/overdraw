extends SceneTree
## README screenshot generator — NOT part of the CI gate.
##
## This helper exists purely to (re)generate the gameplay screenshots that are
## embedded in the README's "Screenshots" section (docs/images/*.png). It is not
## run by tools/check.sh and it is not gameplay code; scripts/tools/ui_smoke.gd
## is the headless gate driver. Unlike that smoke, this one needs a REAL
## renderer, because it captures pixels: `tools/check.sh` runs the engine with
## `--headless`, whose dummy rendering backend draws no color at all (a
## `SubViewport`/window texture readback comes back null). So this script is run
## windowed against an X display, under Xvfb when there is no monitor:
##
##   Xvfb :99 -screen 0 1280x720x24 &                       # a virtual display
##   DISPLAY=:99 godot --path . -s res://scripts/tools/capture_shots.gd
##
## It drives the actual UI (scripts/ui/main.gd) through the same handlers the
## on-screen buttons call — START, HIT, the Anchor target prompt, and a forced
## game-over — from a fixed seed, waiting a few frames after each so the layout
## has settled and been composited, then reading the window texture back to PNG.
## Output directory: $SHOTS_OUT (default /tmp/opencode/shots/out). On success it
## prints SHOTS_OK and quits 0; any failure prints SHOTS_FAIL and quits 1.

const MARKER := "SHOTS_OK"
const HUMAN := 0            ## seat 0 is the local player, named "You"
const SEATS := 4            ## You + 3 bots: enough rivals to fill the table
const SEED := 42            ## never 0 (0 means "take the clock")
const SETTLE := 8           ## frames between a state change and its capture
const OPENING := [9, 8, 7, 6]  ## distinct numbers so the human banks chips, not busts
## Cards still in the deck after the human's draws, so a mid-round capture reads
## like a live game (a "Deck: N" that is not 0, and a bust risk under 100%). The
## values the human already holds (6..10) are the busting draws; the rest are safe.
const LEFTOVER := [1, 2, 3, 4, 5, 11, 12, 2, 4, 6, 8, 10, 12, 1, 3, 5, 7, 9, 11, 2, 3]

var _out := "/tmp/opencode/shots/out"
var _ui = null
var _frames := 0
var _stage := 0
var _wait := 0
var _saved := 0
var _failed := false


func _initialize() -> void:
	var env := OS.get_environment("SHOTS_OUT")
	if env != "":
		_out = env


func _process(_delta: float) -> bool:
	_frames += 1
	if _ui == null:
		# Boot the real main scene; _ready() builds menu + table on the next frames.
		_ui = (load("res://scenes/main.tscn") as PackedScene).instantiate()
		root.add_child(_ui)
		_wait = SETTLE
		return false
	if _wait > 0:
		_wait -= 1
		return false

	match _stage:
		0:
			_grab("1_menu")
			_build_table()
			_wait = SETTLE
		1:
			_grow_human()
			_wait = SETTLE
		2:
			_grab("2_table")
			_build_action()
			_wait = SETTLE
		3:
			_grab("3_action")
			_build_win()
			_wait = SETTLE
		4:
			_grab("4_win")
			_finish()
	_stage += 1
	return false


# ---------------------------------------------------------------- the drive
#
# Everything below calls the same functions scripts/ui/main.gd wires to the
# buttons, so the captured frames are real rendered UI, not mocks. Members are
# untyped on purpose: main.gd has no class_name.

func _build_table() -> void:
	## The START button: a fresh game, so the menu swaps for the table.
	var ui = _ui
	ui.players_spin.value = SEATS
	ui.seed_spin.value = SEED
	ui.bots_check.set_pressed_no_signal(true)
	ui._on_start()
	# Keep bots from auto-playing over the frames we spend settling each shot:
	# without this the bot timer fires between stages and mutates the frame we
	# are trying to capture (0.7 s wait would land during a long software GL draw).
	ui.bot_timer.set_wait_time(100000.0)
	ui.bot_timer.stop()
	_fix_table_layout()


func _fix_table_layout() -> void:
	## WORKAROUND — asset capture only, not a rules path.
	##
	## scripts/ui/main.gd._build_table() reassigns `table` to a MarginContainer
	## and then adds every top-level row (top bar, opponents, middle, my-row,
	## buttons) straight into it. A MarginContainer positions *all* of its
	## children at the same rect, so at rest those five rows overlap in one
	## minimum-height box at the top of the window instead of filling it. This is
	## invisible to the headless gate (`tools/check.sh` asserts no pixels) but it
	## makes a windowed screenshot unusable.
	##
	## The real fix belongs in scripts/ui/main.gd: nest a single VBoxContainer
	## inside the margin and build the rows into *that*. Until then we perform the
	## same reparent here — the widgets, their text and the engine state are all
	## the game's own, only the container arrangement is corrected so the capture
	## shows the intended full-window layout. Remove this once the UI is fixed.
	var ui = _ui
	var margin: Node = ui.table  # main.gd sets `table` to the MarginContainer
	if margin == null or not (margin is MarginContainer):
		return
	# Let the margin itself fill the window (it is a child of the outer VBox).
	(margin as Control).size_flags_vertical = Control.SIZE_EXPAND_FILL
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	for row in margin.get_children():
		margin.remove_child(row)
		box.add_child(row)
	margin.add_child(box)


func _grow_human() -> void:
	## Give the human seat several number cards. hit() hands the turn over after
	## every draw, so we hold the turn on seat 0 between draws (this is an asset
	## driver, not a rules check) over a deck stacked with distinct numbers so no
	## draw busts. Leaves the human on turn: HIT/STAY live, bottom row is theirs.
	var ui = _ui
	var state = ui.state
	if state == null:
		_fail("no GameState after START")
		return
	var cards: Array[Card] = []
	for n in OPENING:
		cards.append(Card.number(n))
	for n in LEFTOVER:
		cards.append(Card.number(n))
	_stack(ui, cards)
	for _i in OPENING.size():
		state.current = HUMAN
		state.phase = GameState.Phase.TURN
		ui._on_hit()
	state.current = HUMAN
	state.phase = GameState.Phase.TURN
	ui.refresh()


func _build_action() -> void:
	## Draw a stacked Anchor: the turn stays with the human and _refresh_center()
	## builds the "Play <card> on:" prompt with a target button per live rival.
	var ui = _ui
	var state = ui.state
	if state == null:
		_fail("no GameState for the action shot")
		return
	var cards: Array[Card] = [Card.anchor()]
	for n in LEFTOVER:
		cards.append(Card.number(n))
	_stack(ui, cards)
	state.current = HUMAN
	state.phase = GameState.Phase.TURN
	ui._on_hit()
	if state.phase != GameState.Phase.ACTION_PENDING:
		_fail("stacked Anchor did not reach ACTION_PENDING")


func _build_win() -> void:
	## The win banner refresh() paints when phase == GAME_OVER. The winner is a
	## bot so the message reads "*** Bot N WINS with M! ***" (the app's own
	## "%s WINS" template is ungrammatical for "You"). A lively final board shows
	## the whole scoreboard on the last turn.
	var ui = _ui
	var state = ui.state
	if state == null:
		_fail("no GameState for the win shot")
		return
	var finals := [187, 90, 140, 212]
	for i in state.players.size():
		state.players[i].total_score = finals[i]
	state.winner = state.players.size() - 1
	state.current = HUMAN
	state.phase = GameState.Phase.GAME_OVER
	ui.refresh()


func _stack(ui, cards: Array[Card]) -> void:
	## Replace the deck with a known draw order. draw() is pop_back(), so append
	## reversed: cards[0] becomes the next draw.
	ui.state.deck._cards.clear()
	for i in range(cards.size() - 1, -1, -1):
		ui.state.deck._cards.append(cards[i])


# ---------------------------------------------------------------- capture

func _grab(shot_name: String) -> void:
	var img: Image = root.get_texture().get_image()
	if img == null or img.get_width() == 0:
		_fail("frame '%s': empty window texture (is a real display in use?)" % shot_name)
		return
	var path := "%s/%s.png" % [_out, shot_name]
	var err := img.save_png(path)
	if err != OK:
		_fail("frame '%s': save_png -> %s (%s)" % [shot_name, path, error_string(err)])
		return
	_saved += 1
	print("SHOT %s %dx%d -> %s" % [shot_name, img.get_width(), img.get_height(), path])


func _finish() -> void:
	if _failed or _saved < 4:
		printerr("SHOTS_FAIL: saved %d shot(s), failed=%s" % [_saved, _failed])
		quit(1)
	else:
		print("%s (%d shots to %s)" % [MARKER, _saved, _out])
		quit(0)


func _fail(what: String) -> void:
	_failed = true
	printerr("SHOTS_FAIL: ", what)

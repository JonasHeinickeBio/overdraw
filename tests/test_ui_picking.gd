extends GutTest
## Mouse-picking tests for the menu/table layers of `scripts/ui/main.gd` (issue #20).
##
## Every earlier GUI check pressed the button handlers by hand, so it never asked
## the question a player asks: does the click *arrive*? The engine's hit-test
## (`Viewport::_gui_find_control_at_pos`, scene/main/viewport.cpp, 4.3-stable) walks
## the tree topmost-first and returns the first control that is visible, contains
## the point and is not `MOUSE_FILTER_IGNORE` — a `Container` at its default
## `MOUSE_FILTER_PASS` counts as that hit. One visible full-screen container
## stacked above the menu therefore swallows every menu click, which is what
## shipped: `_ready()` hid `table`, the *inner* content node, leaving the *outer*
## full-screen layer of the table on screen over the menu.
##
## These tests click for real. A headless run has no compositor, but the Window it
## does have takes a size when the test asks for one — the default 64x64 is too
## small for a click at START to survive `Viewport`'s culling, so the size is set
## here and asserted in `_open_menu`: an environment where that stops working fails
## loudly instead of turning these into silent no-ops. At 1280x720 (the size
## `project.godot` ships) START lands on the rect the issue measured in the browser,
## and `push_input` runs the same hit-test a player's click does.

const VIEWPORT := Vector2(1280, 720)  ## the window size from project.godot
const SEATS := 3
const SEED := 42
const SETTINGS_NAME := "ui_picking_settings.cfg"  ## this suite's own menu file
const SETTINGS_PATH := "user://" + SETTINGS_NAME
# These tests click START, which is what writes the menu's settings
# (`docs/RULES.md §12.1`). Pointing them here rather than at `user://overdraw.cfg`
# keeps a test run out of the player's file, and keeps the player's file out of a
# test: a remembered `humans=2` would open the pass-device gate between the click on
# HIT below and the card it is meant to draw.

var _ui
var _old_size := Vector2.ZERO


func before_each() -> void:
	# The real Window, at the size the shipped window opens at, with the game's own
	# scene in it: the same tree the Web build showed the browser.
	_old_size = get_tree().root.size
	get_tree().root.size = VIEWPORT
	_ui = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	# The menu now keeps its settings between runs and these tests press START, so
	# each one gets a file of its own, removed first: no test may read what an
	# earlier one wrote, and none may touch the player's `user://overdraw.cfg`.
	# Injected before `add_child` because `_ready()` is where the UI reads it.
	_remove_settings()
	_ui.settings_path = SETTINGS_PATH
	get_tree().root.add_child(_ui)


func after_each() -> void:
	# Out of the tree and back the way it was: GUT shares this Window with every
	# other test in the run, and `_ui` owns a Timer that must not outlive the test.
	# `bots_check` is freed first because it is a Node that main.gd deliberately
	# never parents (the retired Humans switch), so nothing else would free it and
	# each test here would report one orphan.
	_remove_settings()
	if is_instance_valid(_ui.bots_check):
		_ui.bots_check.free()
	_ui.free()
	get_tree().root.size = _old_size


func _remove_settings() -> void:
	var dir := DirAccess.open("user://")
	if dir != null and dir.file_exists(SETTINGS_NAME):
		dir.remove(SETTINGS_NAME)


func test_the_headless_window_is_clickable() -> void:
	## The precondition of everything below, kept as a test of its own: if the Window
	## is not the size these tests click in, no assertion here means anything.
	var start := await _open_menu()
	if start == null:
		return
	var rect: Rect2 = start.get_global_rect()
	assert_gt(rect.size.x, 0.0, "START is laid out, not just allocated")
	assert_true(rect.has_point(rect.get_center()),
		"the point these tests click is inside START's own rect")
	assert_eq(_ui.get_child_count(), 4,
		"the UI root is bg, menu, the table layer and the bot timer")


func test_a_real_click_on_start_starts_the_game() -> void:
	## The player's first click, delivered as a mouse event: START must start a game.
	## This is what #20 broke, and it fails again the moment the table layer stops
	## being hidden at its own root node.
	var start := await _open_menu()
	if start == null:
		return
	await _click(start)
	assert_not_null(_ui.state, "a real click on START started a game (#20)")
	assert_false(_ui.menu.visible, "the menu made way for the table")
	assert_true(_ui.table_root.visible, "the table layer is what is on screen now")


func test_a_real_click_on_hit_draws_a_card() -> void:
	## The table's own buttons stay pickable with its layer set to
	## `MOUSE_FILTER_IGNORE`: ignoring a container does not disable its children,
	## which is why input-transparency was a fix and not a rebuild. It also shows the
	## always-visible full-screen `bg` ColorRect (index 0, MOUSE_FILTER_STOP) costs
	## nothing: the hit-test reaches the table's own controls before it.
	await _open_menu()
	await _click(_button("START"))
	assert_not_null(_ui.state, "the START click got through")
	if _ui.state == null:
		return
	var before := int(_ui.state.deck.size())
	await _click(_ui.hit_button)
	assert_eq(int(_ui.state.deck.size()), before - 1,
		"a real click on HIT reached the engine and drew exactly one card")


func test_the_table_layer_is_not_a_blocker_over_the_menu() -> void:
	## The guard for the class of bug rather than the one instance: while the menu is
	## on screen, nothing drawn above it may swallow a click where its own controls
	## are. `_open_menu` asserts the layer is hidden; this asks the stronger question
	## of whether anything above the menu is pickable at that point at all.
	var start := await _open_menu()
	if start == null:
		return
	assert_lt(_ui.menu.get_index(), _ui.table_root.get_index(),
		"the table layer is drawn *above* the menu, which is why it must be hidden")
	assert_eq(_swallowers_above(_ui.menu, start.get_global_rect().get_center()), [],
		"nothing stacked over the menu eats a click where START is")
	assert_eq(_ui.table_root.mouse_filter, Control.MOUSE_FILTER_IGNORE,
		"the full-screen table layer is transparent to input")


func test_a_visible_full_screen_layer_does_block_the_menu() -> void:
	## The regression, asserted as a regression: this is the tree #20 shipped with —
	## the outer table layer visible and `PASS` over the menu. It is what makes the
	## click test above evidence rather than decoration: with those two lines the very
	## same event reaches nothing, and the guard test's own check reports the overlay.
	var start := await _open_menu()
	if start == null:
		return
	_ui.table_root.visible = true
	_ui.table_root.mouse_filter = Control.MOUSE_FILTER_PASS
	assert_eq(_swallowers_above(_ui.menu, start.get_global_rect().get_center()),
		[_ui.table_root], "the guard sees the overlay the player is now clicking through")
	await _click(start)
	assert_null(_ui.state, "with the layer visible over the menu, START never fires")


# ---------------------------------------------------------------- helpers

func _open_menu() -> Button:
	## Lets `_ready()` build the UI and lay it out, pins the seat count and seed (the
	## default seed is 0, which means "take the clock"), and hands back START.
	await wait_process_frames(2)
	var size: Vector2 = get_tree().root.size
	assert_eq(size, VIEWPORT,
		"the picking tests need a %s Window: events outside it are dropped" % VIEWPORT)
	_ui.players_spin.value = SEATS
	_ui.seed_spin.value = SEED
	assert_true(_ui.menu.visible, "a fresh boot shows the menu")
	assert_false(_ui.table_root.visible, "and the table layer is hidden as a whole")
	var start := _button("START")
	assert_not_null(start, "the menu has a START button")
	if start == null:
		return null
	assert_gt(start.get_global_rect().size.x, 0.0,
		"START is laid out in the window, not just allocated")
	return start


func _button(text: String) -> Button:
	## The live button with this label, found by walking the layer that is on screen,
	## so a layout change cannot quietly make a test click nothing.
	var layer: Control = _ui.menu
	if _ui.state != null:
		layer = _ui.table_root
	return _find_button(layer, text)


func _find_button(node: Node, text: String) -> Button:
	for child in node.get_children():
		if child is Button and child.text == text:
			return child
		var found := _find_button(child, text)
		if found != null:
			return found
	return null


func _click(button: Button) -> void:
	## A left press and release at the centre of the button's own rect, pushed
	## through the Window's input path — the same one a real click uses.
	var at: Vector2 = button.get_global_rect().get_center()
	for pressed in [true, false]:
		var ev := InputEventMouseButton.new()
		ev.button_index = MOUSE_BUTTON_LEFT
		ev.pressed = pressed
		ev.position = at
		ev.global_position = at
		get_tree().root.push_input(ev, true)
		await wait_process_frames(1)


func _swallowers_above(layer: Control, at: Vector2) -> Array:
	## Root-level siblings drawn above `layer` that would win a hit-test at `at`.
	var found: Array = []
	for i in range(layer.get_index() + 1, _ui.get_child_count()):
		var sibling := _ui.get_child(i) as Control
		if sibling != null and _swallows(sibling, at):
			found.append(sibling)
	return found


func _swallows(control: Control, at: Vector2) -> bool:
	## What the engine's own walk answers for this branch: a control swallows the
	## point when it is visible in the tree, contains it, and is not
	## `MOUSE_FILTER_IGNORE`. An `IGNORE` container is still searched downward,
	## because its children keep their own mouse filter.
	if not control.is_visible_in_tree():
		return false
	if control.get_global_rect().has_point(at) \
			and control.mouse_filter != Control.MOUSE_FILTER_IGNORE:
		return true
	for child in control.get_children():
		if child is Control and _swallows(child, at):
			return true
	return false

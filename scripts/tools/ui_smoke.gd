extends SceneTree
## Headless GUI smoke — drives the real UI code, not just a boot.
##
## Instantiates `scenes/main.tscn` (whose script builds the whole interface in
## code), then calls the same handler functions the on-screen buttons are wired
## to: menu START and "How to play", the table's HIT / STAY / NEXT ROUND, the
## Anchor/Squall target and Drop buttons, and the bot timer's callback. Every
## click a player can make therefore runs at least once, from a fixed seed, so a
## crash in the UI layer fails `tools/check.sh` instead of waiting for a human.
##
## Usage (tools/check.sh step 5 does this):
##   godot --headless --path . -s res://scripts/tools/ui_smoke.gd
##
## Two signals, because neither alone is enough: a runtime SCRIPT ERROR does not
## change Godot's exit code (it stays 0), so the gate also greps stderr; and an
## error that aborts this script before it can quit would hang the run, so the
## gate runs it under a timeout. On success the script prints one marker line.

const MARKER := "UI_SMOKE_OK"
const HUMAN := 0      ## the UI puts the local player in seat 0, named "You"
const MAX_FRAMES := 120  ## frames to wait for _ready() to have built the UI
const SEATS := 3
const SEED := 42      ## never 0: 0 means "take the clock"

var _ui = null
var _frames := 0
var _drove := false
var _failures := 0
var _checks := 0


func _initialize() -> void:
	# Untyped on purpose: the members live in scripts/ui/main.gd, which has no
	# class_name, so a `Control` type would make every access an unsafe lookup.
	_ui = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	root.add_child(_ui)


func _process(_delta: float) -> bool:
	# _ready() runs when the tree processes its first frame — not inside
	# _initialize() — so the drive has to wait for the UI to exist.
	_frames += 1
	if _ui == null or _ui.menu == null:
		if _frames >= MAX_FRAMES:
			_fail("the main scene never built its UI (menu still null after %d frames)"
				% MAX_FRAMES)
			_finish()
		return false
	if not _drove:
		_drove = true
		_drive()
		_finish()
	return false


# ---------------------------------------------------------------- the drive

func _drive() -> void:
	var ui = _ui
	# The layers are toggled at their full-screen roots (`table_root`), never on the
	# inner content node: a visible full-screen container is a hit for mouse picking
	# even at its default MOUSE_FILTER_PASS, which is what swallowed every menu click
	# in the shipped web build (issue #20). `tests/test_ui_picking.gd` clicks for real.
	_check(ui.menu.visible and not ui.table_root.visible,
		"the menu is what the player first sees, and it is not covered")
	_how_to_play(ui)
	_start(ui)
	_round_with_hit(ui)
	_round_with_stay(ui)
	_anchor_on_a_stacked_deck(ui)
	_squall_then_drop(ui)
	_sound_cues(ui)
	_check(ui.state.log.size() > 0, "the engine log grew")
	_check(ui.last_log_index > 0, "the UI log panel synced with the engine log")


func _how_to_play(ui) -> void:
	## The menu's rules card, driven from the MENU, which is where the player presses
	## the button. This step used to assert that `_show_rules()` wrote its text into
	## `message_label` — and that passed while the player saw nothing, because that
	## label lives inside the table layer, hidden until START. Writing a string is not
	## showing a string, so the checks are now `is_visible_in_tree()` on the control
	## the player reads plus an explicit walk of its ancestors: a rules card parked
	## under any hidden layer fails here instead of shipping.
	_check(not ui.rules_panel.is_visible_in_tree(), "the rules card starts closed")
	_check(_hidden_ancestor(ui, ui.rules_panel) == "", "the closed card is not tucked in a layer")
	ui._show_rules()
	_check(ui.rules_label.text.contains("OVERDRAW"), "'How to play' writes the rules text")
	_check(ui.rules_label.is_visible_in_tree(), "the rules text is on screen, not just in a label")
	_check(_hidden_ancestor(ui, ui.rules_label) == "",
		"no ancestor hides the rules text (hidden by '%s')"
		% _hidden_ancestor(ui, ui.rules_label))
	_check(not ui.table_root.visible, "showing the rules does not uncover the table layer")
	_check(not ui.menu_center.is_visible_in_tree(), "the card replaces the menu body")
	ui._hide_rules()
	_check(not ui.rules_panel.is_visible_in_tree(), "Close hides the rules card")
	_check(ui.menu_center.is_visible_in_tree(), "Close returns to the menu")
	_check(ui.menu.visible and not ui.table_root.visible,
		"the player is back on the visible menu")


func _hidden_ancestor(root_node: Node, c: Control) -> String:
	## The name of the first hidden ancestor of `c`, walking up to `root_node`
	## inclusive ("" when none is). `is_visible_in_tree()` already folds this in;
	## naming the layer is what makes a failure readable, and this is the assertion
	## that catches the shipped bug — a visible label inside a hidden layer.
	var node: Node = c.get_parent()
	while node != null:
		if node is Control and not (node as Control).visible:
			return node.name
		if node == root_node:
			return ""
		node = node.get_parent()
	return ""


func _start(ui) -> void:
	## The START button: 3 bot-filled seats, fixed seed.
	ui.players_spin.value = SEATS
	ui.seed_spin.value = SEED
	ui.bots_check.set_pressed_no_signal(true)
	ui._on_start()
	var state = ui.state
	_check(state != null, "START created a GameState")
	if state == null:
		return
	_check(state.players.size() == SEATS, "START filled %d seats" % SEATS)
	_check(state.round_number == 1, "the game starts in round 1")
	_check(not ui.menu.visible and ui.table_root.visible and ui.table.is_visible_in_tree(),
		"START swaps the menu out for the table")
	_check(state.players[HUMAN].name == "You", "seat 0 is named 'You'")
	_check(state.players[1].name == "Bot 1" and state.players[2].name == "Bot 2",
		"bot seats are named 'Bot 1..N' (1-based, same as the CLI)")
	var human_label := _panel_name(ui, HUMAN)
	_check(human_label == "You",
		"the seat panel reads 'You' for the human (got '%s')" % human_label)
	var bot_label := _panel_name(ui, 1)
	_check(bot_label == "Bot 1",
		"the seat panel reads 'Bot 1' for the first bot (got '%s')" % bot_label)
	_check(_opponents_listed(ui) == ["Bot 1", "Bot 2"],
		"on the human's turn the row lists the rivals, not the seat whose hand is "\
		+ "shown (got %s)" % ", ".join(_opponents_listed(ui)))


func _round_with_hit(ui) -> void:
	## Round 1: the human's HIT button (seat 0 takes the first turn as dealer),
	## then hand the remaining seats to the bot handler until the round ends,
	## then NEXT ROUND. A draw ends the seat's turn, so HIT cannot also cover STAY.
	if ui.state == null:
		return
	var state = ui.state
	var held := _cards_in_play(ui)
	ui._on_hit()
	_check(_cards_in_play(ui) > held or state.players[HUMAN].busted
		or state.pending_action != null, "HIT reached the engine (card, bust or action)")
	_check(state.phase == GameState.Phase.TURN or state.phase == GameState.Phase.ACTION_PENDING,
		"the game is still playable after HIT (phase %s)" % _phase(ui))
	_play_out_round(ui, "round 1 (after HIT)")
	if state.phase != GameState.Phase.ROUND_END:
		_check(false, "expected ROUND_END after round 1, got phase %s" % _phase(ui))
		return
	ui._on_next_round()
	_check(state.round_number == 2, "NEXT ROUND started round 2")


func _round_with_stay(ui) -> void:
	## A fresh game, so the human is dealer again and the STAY button can be
	## pressed on seat 0 without waiting for the bots to hand the turn over.
	if not _restart(ui, "a second START (the button is reusable)"):
		return
	var state = ui.state
	_check(state.current == HUMAN, "the dealer seat (0) takes the first turn")
	ui._on_stay()
	_check(state.players[HUMAN].banked, "STAY banked the human's seat")
	_check(not state.players[HUMAN].active, "STAY took the human's seat out of the round")
	_play_out_round(ui, "the STAY round")


func _anchor_on_a_stacked_deck(ui) -> void:
	## The Anchor path, forced: START again, stack the deck so the next draw is
	## an Anchor (see AGENTS.md — `deck._cards` manipulation is the supported way
	## to deal a known card), HIT, then press the target button the UI built.
	if not _restart(ui, "a third START"):
		return
	var state = ui.state
	_stack(ui, Card.anchor())
	ui._on_hit()
	_check(state.phase == GameState.Phase.ACTION_PENDING,
		"drawing an Anchor parks the game in ACTION_PENDING (phase %s)" % _phase(ui))
	_check(_live_buttons(ui) >= 2,
		"ACTION_PENDING built target and Drop buttons for the human (%d found)"
		% _live_buttons(ui))
	# The turn has not moved, so the hand area still shows the acting seat and the
	# centre shows the card it is playing: the row must not list that seat as well.
	_check(_opponents_listed(ui) == ["Bot 1", "Bot 2"],
		"ACTION_PENDING does not repeat the acting seat in the opponents row (got %s)"
		% ", ".join(_opponents_listed(ui)))
	var target := _valid_target(ui)
	if target >= 0:
		var was_banked: bool = state.players[target].banked
		ui._on_action_target(target)
		_check(state.players[target].banked and not was_banked,
			"the target button banked the seat the Anchor was played on")
		_check(state.phase != GameState.Phase.ACTION_PENDING, "the action was resolved")
	else:
		_check(false, "no legal Anchor target in a 3-seat round")
	_play_out_round(ui, "the Anchor round")


func _squall_then_drop(ui) -> void:
	## The Drop path, forced the same way: a Squall drawn on purpose and then
	## declined instead of played.
	if not _restart(ui, "a fourth START"):
		return
	var state = ui.state
	_stack(ui, Card.squall())
	ui._on_hit()
	_check(state.phase == GameState.Phase.ACTION_PENDING,
		"drawing a Squall parks the game in ACTION_PENDING (phase %s)" % _phase(ui))
	ui._on_drop()
	_check(state.pending_action == null and state.phase == GameState.Phase.TURN,
		"DROP discarded the pending Squall and returned to the turn")
	# The deck is empty by design here, so the rest of the round walks the
	# engine's exhausted-deck branch through the bot handler.
	_play_out_round(ui, "the Squall-drop round")
	_check(ui.message_label.text != "", "the message line was written")


# ---------------------------------------------------------------- helpers
#
# Every helper takes the driver's UI node untyped: scripts/ui/main.gd carries no
# class_name, so there is no type to name, and its handlers are exactly the ones
# the buttons connect to — calling them by name is the point.

func _sound_cues(ui) -> void:
	## Optional UI sound. The generator is pure (no device), the switch ships OFF,
	## and firing a real state transition through the wired UI must run the whole
	## play path under the headless dummy audio driver without a crash or an engine
	## error — which is what would otherwise break `tools/check.sh` step 5.
	var snd = ui.sound
	_check(snd != null, "the UI built its UiSound")
	if snd == null:
		return
	# (a) each named tone is a real, short, non-silent 44.1 kHz mono stream.
	for tone in UiSound.stream_names():
		var s: AudioStreamWAV = snd.stream(tone)
		_check(s != null, "tone '%s' was generated" % tone)
		if s == null:
			continue
		_check(s.mix_rate == UiSound.RATE and not s.stereo,
			"tone '%s' is %d Hz mono" % [tone, UiSound.RATE])
		_check(s.get_length() > 0.0 and s.get_length() < 0.5,
			"tone '%s' is a short cue (%.3fs)" % [tone, s.get_length()])
		_check(_peak(s) > 0.0, "tone '%s' is not silent" % tone)
	# (b) opt-in: the switch and the helper both start muted, so a fresh boot opens
	# no audio device at all.
	_check(snd.muted, "sound starts muted")
	_check(not ui.sound_toggle.button_pressed, "the Sound switch is off by default")
	# (c) flip the switch (this drives _on_sound_toggled via the toggled signal),
	# then fire a real transition: HIT draws a card and plays its cue.
	ui.sound_toggle.button_pressed = true
	_check(not snd.muted, "the Sound switch unmutes the helper")
	if not _restart(ui, "the sound smoke"):
		return
	ui._on_hit()
	_check(ui.sound_player.playing, "firing HIT with sound on started the player")
	ui.sound_player.stop()  # leave the device idle before the driver quits


func _peak(s: AudioStreamWAV) -> float:
	## Loudest sample in a 16-bit PCM stream, as a 0..1 magnitude (non-silent > 0).
	var d: PackedByteArray = s.data
	var hi := 0
	for i in range(0, d.size() - 1, 2):
		var v := absi(d.decode_s16(i))
		if v > hi:
			hi = v
	return float(hi) / 32767.0


func _restart(ui, what: String) -> bool:
	## Press START for a fresh round-1 game; false when the UI did not take it.
	ui._on_start()
	_check(ui.state != null and ui.state.round_number == 1, "worked after %s" % what)
	return ui.state != null and ui.state.round_number == 1


func _stack(ui, card: Card) -> void:
	## Replace the deck with a single known card. `draw()` is `pop_back()`, so
	## appending one card makes it the next draw.
	ui.state.deck._cards.clear()
	ui.state.deck._cards.append(card)


func _play_out_round(ui, label: String) -> void:
	## Runs one round to ROUND_END through the UI handlers only: the bot timer's
	## callback for bot seats (the same function the Timer's `timeout` is wired
	## to), STAY for the human, and the target / Drop buttons for a drawn action.
	## Calling the timer's callback directly keeps the smoke from depending on
	## wall-clock time passing.
	var state = ui.state
	var guard := 0
	while state.phase == GameState.Phase.TURN or state.phase == GameState.Phase.ACTION_PENDING:
		guard += 1
		if guard > 200:
			_check(false, "%s did not end within 200 handler calls" % label)
			return
		if state.phase == GameState.Phase.ACTION_PENDING:
			if ui._is_bot(state.current):
				ui._on_bot_timer()
			elif _valid_target(ui) >= 0:
				ui._on_action_target(_valid_target(ui))
			else:
				ui._on_drop()
		elif ui._is_bot(state.current):
			ui._on_bot_timer()
		else:
			ui._on_stay()
	_check(state.phase == GameState.Phase.ROUND_END or state.phase == GameState.Phase.GAME_OVER,
		"%s ended (phase %s)" % [label, _phase(ui)])


func _valid_target(ui) -> int:
	## First seat an Anchor/Squall may legally be played on, or -1. Mirrors the
	## target buttons _refresh_center() builds, so the smoke clicks what a player
	## would actually be shown.
	for i in range(ui.state.players.size()):
		if i != ui.state.current and ui.state.is_player_in_turn(ui.state.players[i]):
			return i
	return -1


func _live_buttons(ui) -> int:
	## Buttons _refresh_center() added and has not freed yet. The freed ones only
	## leave the tree at the end of the frame, which this single-frame drive
	## never reaches, so count the live ones.
	var n := 0
	for child in ui.action_box.get_children():
		if child is Button and not child.is_queued_for_deletion():
			n += 1
	return n


func _opponents_listed(ui) -> Array[String]:
	## The names in the opponents row right now, in the order the player reads them.
	## `_rebuild_opponents` frees the previous row with `queue_free()`, and this drive
	## never reaches the end of a frame, so the children still in the tree are the
	## ones the player sees.
	var names: Array[String] = []
	for panel in ui.opponents_box.get_children():
		if panel.is_queued_for_deletion():
			continue
		names.append(panel.get_child(0).get_child(0).text)
	return names


func _panel_name(ui, i: int) -> String:
	## The name line of seat i's panel, exactly as the player reads it. The panel
	## is built but never added to the tree, so it is freed again here.
	var panel = ui._player_panel(i)
	var text: String = panel.get_child(0).get_child(0).text
	panel.free()
	return text


func _cards_in_play(ui) -> int:
	## Cards held by every seat — it grows with each draw, so it proves the click
	## reached the engine instead of being swallowed by the UI.
	if ui.state == null:
		return -1
	var total := 0
	for p in ui.state.players:
		total += p.round_cards.size()
	return total


func _phase(ui) -> String:
	return GameState.Phase.keys()[ui.state.phase]


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fail(what)


func _fail(what: String) -> void:
	_failures += 1
	printerr("UI_SMOKE_FAIL: ", what)


func _finish() -> void:
	if _failures == 0:
		print("%s (%d checks, %d seats, seed %d)" % [MARKER, _checks, SEATS, SEED])
		quit(0)
	else:
		# Deliberately not the MARKER string: the gate greps for it, and a run
		# that failed its own checks must never look like it printed it.
		printerr("ui_smoke: FAILED %d check(s)" % _failures)
		quit(1)

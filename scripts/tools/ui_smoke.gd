extends SceneTree
## Headless GUI smoke — drives the real UI code, not just a boot.
##
## Instantiates `scenes/main.tscn` (whose script builds the whole interface in
## code), then calls the same handler functions the on-screen buttons are wired
## to: menu START and "How to play", the table's HIT / STAY / NEXT ROUND, the
## Anchor/Squall target and Drop buttons, the READY button, and the bot timer's
## callback. Every click a player can make therefore runs at least once, from a
## fixed seed, so a crash in the UI layer fails `tools/check.sh` instead of
## waiting for a human.
##
## The hotseat steps (`_hotseat_steps`) drive the same buttons adversarially: they
## ask what a player is *shown* while the device changes hands, when READY is
## pressed twice, when the seat before them busted, when an action parks the clock
## on them mid-turn, and when a bot turn sits between two humans.
##
## The palette step (`_card_palette`) drives the menu's Colorblind switch and reads the
## card faces back off the UI: the shipped colours with the switch off, the
## colourblind-safe set with one shape per kind with it on, and the table already on
## screen redrawn in both directions.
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
const HOTSEAT_SEATS := 2    ## a table of nothing but humans: pure pass-and-play
const HOTSEAT_HUMANS := 2   ## humans sharing the device on every hotseat table here
## The menu's remembered settings normally live in `user://overdraw.cfg`. This run
## uses a scratch file of its own, cleared before the scene is built, so it neither
## reads nor overwrites what the player left behind — and so the "a first run shows
## today's defaults" checks below are about the UI and not about this machine.
const SCRATCH_NAME := "ui_smoke_settings.cfg"  ## the same file, for DirAccess calls
const SCRATCH_SETTINGS := "user://" + SCRATCH_NAME
const DEFAULT_PLAYERS := 3  ## the seat count `main.gd` builds its spinner with

var _ui = null
var _frames := 0
var _drove := false
var _failures := 0
var _checks := 0


func _initialize() -> void:
	_remove_scratch_settings()
	# Untyped on purpose: the members live in scripts/ui/main.gd, which has no
	# class_name, so a `Control` type would make every access an unsafe lookup.
	_ui = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	# Before `add_child`, because `_ready()` is where the UI reads the file.
	_ui.settings_path = SCRATCH_SETTINGS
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
	_first_run_menu(ui)
	_how_to_play(ui)
	_menu_keys(ui)
	_start(ui)
	_round_with_hit(ui)
	_round_with_stay(ui)
	_anchor_on_a_stacked_deck(ui)
	_squall_then_drop(ui)
	_table_keys(ui)
	# Before `_sound_cues`, which unmutes the sound helper for the rest of the run:
	# the hotseat steps fire real transitions and must not start opening a device.
	_hotseat_steps(ui)
	_gate_keys(ui)
	_card_palette(ui)
	_sound_cues(ui)
	# Last, because it unmutes the helper (a remembered "sound on" does that) and
	# leaves the menu controls on the values it wrote to the scratch file.
	_settings_roundtrip(ui)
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


# ---------------------------------------------------------------- first run

func _first_run_menu(ui) -> void:
	## With no settings file to read, the menu this run sees is the menu a first run
	## shows, and it has to be the one the UI has always shipped with: 3 seats, one
	## human, seed 0, sound off. The persistence layer is only allowed to change
	## those numbers from the second run onwards, so this is the check that says so —
	## and it can only be made here, where the driver controls the path
	## (`SCRATCH_SETTINGS`, removed in `_initialize`) and no earlier step has pressed
	## START to write a file.
	_check(ui.settings_path == SCRATCH_SETTINGS,
		"the UI is reading the driver's scratch settings path, not the player's file")
	_check(not FileAccess.file_exists(SCRATCH_SETTINGS),
		"and there is no file there to read: this is a first run")
	_check(int(ui.players_spin.value) == DEFAULT_PLAYERS,
		"a first run seats %d players (got %d)" % [DEFAULT_PLAYERS, ui.players_spin.value])
	_check(ui.humans_option.selected == 0,
		"a first run plays with one human against bots (option %d)"
		% ui.humans_option.selected)
	_check(int(ui.seed_spin.value) == 0,
		"a first run seeds from the clock (got %d)" % int(ui.seed_spin.value))
	_check(not ui.sound_toggle.button_pressed, "a first run has the Sound switch off")
	_check(not ui.colorblind_toggle.button_pressed,
		"a first run has the Colorblind switch off")
	_check(not ui.colorblind,
		"and the safe palette is not in use: a first run draws the faces it always drew")
	_check(_switch_row(ui, "Colorblind"),
		"the Colorblind switch is a labelled row of the menu, like Players and Sound")
	_check(not ui.bots_check.button_pressed,
		"and the retired fill-with-bots switch is still released, as it always was")
	_check(not FileAccess.file_exists(SCRATCH_SETTINGS),
		"loading settings writes nothing: only START does")


# ---------------------------------------------------------------- keyboard

func _menu_keys(ui) -> void:
	## The menu's keyboard, pushed as real key events through the Window: Space is not
	## an action there, a field the player is typing a seed into owns the keyboard, a
	## press aimed at a focused button belongs to that button, the rules card cannot
	## be started through, and Enter with nothing focused is START. That last one is
	## what makes `_start` below start a second game, the reuse `_restart` asserts.
	_key(KEY_SPACE, 32)
	_check(ui.state == null, "SPACE on the menu starts no game")
	_check(ui.menu.visible and not ui.table_root.visible,
		"and leaves the menu on screen")
	var field: LineEdit = ui.seed_spin.get_line_edit()
	# A `SpinBox` is not in the focus chain itself (`focus_mode` NONE: focusing it is
	# an engine warning), so the field a player types a seed into is its `LineEdit`.
	field.grab_focus()
	# The typing case, from both sides. First what the engine does with it: a printable
	# key carrying its text — what an OS sends, and so what the web build delivers — is
	# eaten by the field and never reaches the shortcut layer at all. Asserting the
	# field is what stops this from going green on a layer that simply did not see a
	# key nobody had to refuse.
	_key(KEY_SPACE, 32)
	_check(field.text.contains(" "),
		"the focused seed field took the Space itself (text '%s')" % field.text)
	_check(ui.state == null, "SPACE typed into the seed field starts no game")
	# And what the UI says about a keyboard it does not hold: `_key_is_taken()` is the
	# guard the shortcut layer asks first, and a control being typed into is its point.
	_check(ui._key_is_taken(), "the UI reports the focused seed field owns the keyboard")
	_key(KEY_ENTER, 13)
	_check(ui.state == null, "ENTER in the seed field is a submitted field, not a START")
	field.text = ""  # do not leave a half-typed seed behind for the next START
	# The press aimed at a control: Enter on "How to play" must be that button, and
	# only that button. A focused, enabled Button fires its own `pressed` and still
	# leaves the key unhandled (measured on 4.8), so without the focus guard this one
	# press would answer twice — starting a game behind the player's back while the
	# rules card opened. This is the check that would go red if `_key_is_taken()`
	# stopped minding buttons.
	var rules := _button_by_text(ui.menu, "How to play")
	_check(rules != null, "the menu has a 'How to play' button to focus")
	if rules == null:
		return
	rules.grab_focus()
	_check(ui._key_is_taken(), "a focused, live button owns the keyboard")
	_key(KEY_ENTER, 13)
	_check(ui.state == null, "ENTER on 'How to play' starts no game")
	_check(ui.rules_panel.visible and not ui.menu_center.visible,
		"and it is the button's own press that answered: the rules card is open")
	ui._hide_rules()
	# Hiding a focused control releases the focus (measured), which is what keeps the
	# menu's fields from holding the keyboard once the table is up.
	_check(not ui._key_is_taken(), "with nothing focused the keys are the UI's to answer")
	ui._show_rules()
	_key(KEY_ENTER, 13)
	_check(ui.state == null, "ENTER with the rules card open starts no game")
	ui._hide_rules()
	# The one key the menu does answer for itself. The seed goes back to 0 first, so
	# this throwaway game is not the one the rest of the drive reads.
	ui.players_spin.value = SEATS
	ui.seed_spin.value = 0
	_key(KEY_ENTER, 13)
	_check(ui.state != null, "ENTER with nothing focused on the menu is START")
	_check(not ui.menu.visible and ui.table_root.visible,
		"and the key put the table on screen")


func _table_keys(ui) -> void:
	## Space and Enter on the table: which action each key is, that a table button can
	## never be the control holding a key, and that a key with no answer (a bot on the
	## clock, a key that means nothing here) does nothing at all. The human always gets
	## the first turn of the round as dealer, so the first press here always has live
	## HIT and STAY in front of it. `state` is re-read after every restart: START
	## replaces the game, and an old reference would assert against a deck that is no
	## longer the one on screen.
	if not _restart(ui, "the keyboard walk"):
		return
	var state = ui.state
	_check(state.current == HUMAN and not ui.hit_button.disabled
		and not ui.stay_button.disabled,
		"the keyboard walk starts on the human's own live turn")
	# (1) Enter is the one action the table is asking for: bank. A wrong draw cannot
	# be undone, so the destructive key is deliberately not on Enter.
	var deck := int(state.deck.size())
	_key(KEY_ENTER, 13)
	_check(state.players[HUMAN].banked, "ENTER banked the human's seat")
	_check(int(state.deck.size()) == deck,
		"and Enter drew nothing on the way: banking was the whole of it")
	# (2) Once the round is over the same key is the next round, because that is the
	# only thing left to ask for.
	_play_out_round(ui, "the Enter-bank round")
	if state.phase != GameState.Phase.ROUND_END:
		_check(false, "the Enter-bank round did not end (phase %s)" % _phase(ui))
		return
	_check(ui.next_button.visible and ui.hit_button.disabled and ui.stay_button.disabled,
		"at ROUND_END the table offers NEXT ROUND and nothing else")
	_key(KEY_ENTER, 13)
	_check(state.round_number == 2, "ENTER took the next round")
	# (3) Space is HIT, and it draws exactly the card that was on the deck.
	if not _restart(ui, "the SPACE table"):
		return
	state = ui.state
	_force_row(ui, HUMAN, 5)
	_stack_deck(ui, [12, 11])
	var held := _cards_in_play(ui)
	_key(KEY_SPACE, 32)
	_check(_cards_in_play(ui) == held + 1,
		"SPACE drew exactly one card (%d faces on the table before, %d after)"
		% [held, _cards_in_play(ui)])
	_check(_row_faces(ui, "You") == ["5", "12"],
		"and it was the card that was on top of the deck (row %s)"
		% ", ".join(_row_faces(ui, "You")))
	# (4) The button under the cursor must never be the thing holding these keys. On the
	# desktop a click leaves that button focused, and a focused button answers Space and
	# Enter with its own `pressed` (measured on 4.8, and asserted where it is reachable —
	# the menu's own button — in `_menu_keys`): the player who clicked HIT and then
	# pressed Enter, meaning to bank, would instead draw a second card. So the table's
	# four buttons are kept out of the focus chain (`_big_button`). A pushed mouse event
	# does not reach a laid-out button in a headless run, so the click itself cannot be
	# reproduced here — but the state it leaves behind can be asked for directly: the
	# button does not take the focus, and the Enter that follows banks. Take the
	# focus_mode line away and both checks here go red, the second one on a drawn card.
	if not _restart(ui, "the clicked-HIT table"):
		return
	state = ui.state
	for b in [ui.hit_button, ui.stay_button, ui.ready_button, ui.next_button]:
		_check(b.focus_mode == Control.FOCUS_NONE,
			"'%s' is out of the focus chain, so a click on it leaves no key behind" % b.text)
	ui.hit_button.grab_focus()
	_check(not ui._key_is_taken(), "and asking the live HIT for the keyboard does not get it")
	held = _cards_in_play(ui)
	deck = int(state.deck.size())
	_key(KEY_ENTER, 13)
	_check(state.players[HUMAN].banked and _cards_in_play(ui) == held
		and int(state.deck.size()) == deck,
		"so ENTER on that frame banks instead of drawing again (faces %d -> %d, deck %d -> %d)"
		% [held, _cards_in_play(ui), deck, int(state.deck.size())])
	# (5) Now move the turn off the human for real: a row of 9 drawing 7 is 16, and the
	# 12 under it busts it at 28, which hands the table to seat 1, a bot whose timer the
	# driver never lets fire. HIT goes dead, nothing holds a key, and the layer has
	# nothing to offer either.
	if not _restart(ui, "the bot's frame"):
		return
	state = ui.state
	_force_row(ui, HUMAN, 9)
	_stack_deck(ui, [7, 12])
	ui._on_hit()
	_check(ui.hit_button.disabled and state.current != HUMAN,
		"HIT is disabled while the turn has moved off the human")
	_check(not ui._key_is_taken(), "and nothing on a bot's frame owns the keyboard")
	deck = int(state.deck.size())
	_key(KEY_SPACE, 32)
	_key(KEY_ENTER, 13)
	_check(int(state.deck.size()) == deck,
		"SPACE and Enter draw nothing while a bot is on the clock")
	# (6) A key that is bound to nothing here.
	_key(KEY_A, 97)
	_check(int(state.deck.size()) == deck, "an unbound key is not an action either")



func _gate_keys(ui) -> void:
	## The keyboard against the pass-device gate — the one place a shortcut could
	## have become a way around `docs/RULES.md` §9 instead of another route to the
	## same handlers. So both halves are asserted: a gated frame does not act for the
	## next player even when its button is forced live, and Enter on that frame is the
	## READY press the screen is asking for.
	if not _start_hotseat(ui, HOTSEAT_SEATS, HOTSEAT_HUMANS, "the keyboard gate walk"):
		return
	var state = ui.state
	var deck := int(state.deck.size())
	var logged := int(state.log.size())
	_check(ui._gate_on() and ui.hit_button.disabled and ui.stay_button.disabled,
		"the walk starts behind the gate, both turn buttons dead")
	_key(KEY_SPACE, 32)
	_check(int(state.deck.size()) == deck and int(state.log.size()) == logged,
		"SPACE on a gated frame draws nothing and logs nothing")
	# The stronger question: does the key go through the handler, or around it? With
	# the button forced live, only `_on_hit`'s own gate test stands between a stray
	# Space and the next player's hand.
	ui.hit_button.disabled = false
	_key(KEY_SPACE, 32)
	_check(int(state.deck.size()) == deck and int(state.log.size()) == logged
		and not state.players[state.current].banked and ui._gate_on(),
		"SPACE stays inert while the gate is up even with HIT forced live: it reached "
		+ "_on_hit, guard and all, instead of the engine")
	_key(KEY_ENTER, 13)
	_check(not ui._gate_on() and ui.shown_seat == state.current,
		"ENTER on a gated frame is the READY press the screen is asking for")
	_check(int(state.deck.size()) == deck and int(state.log.size()) == logged,
		"and letting the next player through is not an action for them: still no draw")
	# The gate is down now, so the same key is the turn's own accept again.
	_key(KEY_ENTER, 13)
	_check(state.players[HUMAN].banked,
		"with the gate down, ENTER is the table's accept again (banked %s)"
		% state.players[HUMAN].banked)
	# Back to the single-human menu the rest of the drive expects (the same reset
	# `_hotseat_steps` does at its end).
	ui.bots_check.set_pressed_no_signal(true)
	ui.humans_option.select(0)
	ui.players_spin.value = SEATS


# ---------------------------------------------------------------- card palette

func _card_palette(ui) -> void:
	## The opt-in colourblind-safe palette, driven from the menu switch exactly as a
	## player drives it. Three promises, in the order the failure modes matter:
	##
	##   * with the switch OFF the card faces are the ones the UI has always drawn, and
	##     no card carries a marker — the default path is not merely similar, it is the
	##     same tree (`docs/RULES.md §13`);
	##   * with it ON the five special kinds are told apart by shape as well as by
	##     colour, and no two of the six faces share a colour, which is the whole point
	##     of the set (the shipping palette's two closest faces are the bonus and the
	##     multiplier, 2.2 delta-E apart for a deuteranope);
	##   * a table already on screen is redrawn when the switch moves, and redrawn back
	##     when it moves again — a palette that only applied to the next game would
	##     leave the player staring at the old colours.
	var kinds := _kind_cards()
	var off := {}  # kind -> the face colour that kind has with the switch off
	for c in kinds:
		var plain := _view_of(ui, c)
		off[c.kind] = _face_of(plain)
		_check(_marks_in(plain).is_empty(),
			"a %s face carries no marker while the switch is off" % c.display_name())
		plain.free()
	ui.colorblind_toggle.button_pressed = true  # as a press does: it runs the handler
	_check(ui.colorblind, "the Colorblind switch is what puts the safe palette in use")
	var on := {}
	var shapes := {}
	for c in kinds:
		var view := _view_of(ui, c)
		on[c.kind] = _face_of(view)
		var marks := _marks_in(view)
		if c.kind == Card.Kind.NUMBER:
			_check(marks.is_empty(), "a number card stays plain: its digits are its marker")
			_check(on[c.kind] == off[c.kind], "and keeps the paper face it has always had")
		else:
			_check(marks.size() == 1, "a %s face gains one marker" % c.display_name())
			_check(on[c.kind] != off[c.kind], "and the kind's colour changes with it")
			for m in marks:
				shapes[c.kind] = m.shape
		view.free()
	_check(shapes.size() == 5 and _duplicate(shapes.values()) == "",
		"every kind but NUMBER has its own shape (shapes %s)" % str(shapes.values()))
	var dup := _duplicate(on.values())
	_check(dup == "", "no two kinds wear the same face in the safe palette (%s)" % dup)
	# A table that is already standing has to change with the switch, not just the next
	# one to be dealt. The switch is on while the game below is dealt, so the card the
	# drive deals next is drawn in the safe palette — an `x2` rather than an action card,
	# because an Anchor or a Squall is retired into `pending_action` and never reaches a
	# row — and putting the switch back has to repaint the face on screen.
	if not _restart(ui, "the colourblind step"):
		return
	_stack(ui, Card.multiplier())
	ui._on_hit()
	var live := _face_by_name(ui.table, Card.multiplier().display_name())
	if live == null:
		_check(false, "the table did not draw the x2 the step dealt")
		return
	_check(_marks_in(live).size() == 1, "the face on screen carries its marker")
	_check(_face_of(live) == on[Card.Kind.MULTIPLIER],
		"and is filled with the safe palette's colour, not the one it was built in")
	ui.colorblind_toggle.button_pressed = false
	_check(not ui.colorblind, "turning the switch off hands the shipped palette back")
	var back := _face_by_name(ui.table, Card.multiplier().display_name())
	if back == null:
		_check(false, "the table lost the x2 on the way back")
		return
	_check(_marks_in(back).is_empty(), "the marker on screen goes with the switch")
	_check(_face_of(back) == off[Card.Kind.MULTIPLIER],
		"and the face on screen is the colour it had before any of this")


func _kind_cards() -> Array:
	## One card of every kind, in `Card.Kind` order. Real `Card`s rather than kind
	## integers: the palette is a property of the face `make_card_view` paints.
	return [Card.number(7), Card.bonus(2), Card.multiplier(), Card.anchor(),
		Card.squall(), Card.parachute()]


func _view_of(ui, c: Card) -> PanelContainer:
	## A card face built by the UI itself, unparented. Free it after reading it.
	return ui.make_card_view(c)


func _face_of(view: PanelContainer) -> Color:
	## The colour a card face is filled with, off the stylebox the UI put on it.
	return (view.get_theme_stylebox("panel") as StyleBoxFlat).bg_color


func _marks_in(view: PanelContainer) -> Array:
	## The marker children of a card face (`CardKindMark` only, so the card's own label
	## is not counted as one).
	var marks: Array = []
	for child in view.get_children():
		if child is CardKindMark:
			marks.append(child)
	return marks


func _face_by_name(node: Node, wanted: String) -> PanelContainer:
	## The first card face drawn anywhere below `node` whose tooltip is that display name
	## (null when none is). The search is by face rather than by index because the table
	## rebuilds its rows on every refresh, and the `x2` the step deals could land in the
	## hand area or in a rival's row depending on whose turn it became.
	for child in node.get_children():
		if child.is_queued_for_deletion():
			continue
		var panel := child as PanelContainer
		if panel != null and panel.tooltip_text == wanted:
			return panel
		var found := _face_by_name(child, wanted)
		if found != null:
			return found
	return null


func _switch_row(ui, text: String) -> bool:
	## True when the menu shows `text` as the label of a row whose control is a
	## `CheckBox` — the shape of the Sound row. A switch in the settings list is what a
	## player looks for, so the row is checked for being one and not merely for existing.
	var label := _label_by_text(ui.menu, text)
	if label == null:
		return false
	var row := label.get_parent() as HBoxContainer
	if row == null or row.get_child_count() < 2:
		return false
	return row.get_child(1) is CheckBox


func _label_by_text(node: Node, text: String) -> Label:
	## The first `Label` below `node` showing exactly `text`, depth first (null if none).
	for child in node.get_children():
		var l := child as Label
		if l != null and l.text == text:
			return l
		var found := _label_by_text(child, text)
		if found != null:
			return found
	return null


func _duplicate(values: Array) -> String:
	## The entries that appear more than once, for a failure message ("" when none do).
	## A `Color` is hashable and compares by value, which is what a face-colour check
	## needs; the shape check rides on the same rule with ints.
	var seen := {}
	var again := {}
	for v in values:
		if seen.has(v):
			again[v] = true
		seen[v] = true
	var out := ""
	for v in again:
		out += str(v) + " "
	return out



# ---------------------------------------------------------------- settings


func _settings_roundtrip(ui) -> void:
	## The menu remembering itself, through a real file on the driver's scratch path:
	## START writes what the controls show, and reading the file back puts those
	## values in the controls. Then the three ways a file can fail to be a settings
	## file — corrupt, or holding a value of the wrong type or the wrong range — each
	## leave the menu alone. None of them may print an engine error, and that half is
	## not asserted here but by the gate itself: `tools/check.sh` stage 5 greps this
	## run's stderr, so a corrupt file that reached `ConfigFile.parse` would fail the
	## build at this step instead of in the player's window.
	if FileAccess.file_exists(SCRATCH_SETTINGS):
		_remove_scratch_settings()
	ui.players_spin.value = 5
	ui.humans_option.select(2)
	ui.seed_spin.value = 777
	ui.sound_toggle.button_pressed = true  # as a press does: it unmutes the helper
	ui.colorblind_toggle.button_pressed = true  # and this one redraws the faces
	ui._on_start()
	_check(FileAccess.file_exists(SCRATCH_SETTINGS),
		"START wrote the settings file it reads back")
	var saved := ConfigFile.new()
	_check(saved.load(SCRATCH_SETTINGS) == OK, "and what it wrote is readable")
	_check(int(saved.get_value("menu", "players", 0)) == 5,
		"the seat count was remembered (got %s)" % saved.get_value("menu", "players", 0))
	_check(int(saved.get_value("menu", "humans", 0)) == 3,
		"the human count was remembered (got %s)" % saved.get_value("menu", "humans", 0))
	_check(int(saved.get_value("menu", "seed", 0)) == 777,
		"the seed was remembered (got %s)" % saved.get_value("menu", "seed", 0))
	_check(bool(saved.get_value("menu", "sound", false)),
		"the Sound switch was remembered (got %s)" % saved.get_value("menu", "sound", false))
	_check(bool(saved.get_value("menu", "colorblind", false)),
		"the Colorblind switch was remembered (got %s)"
		% saved.get_value("menu", "colorblind", false))
	var keys: Array[String] = []
	for k in saved.get_section_keys("menu"):
		keys.append(str(k))
	keys.sort()
	_check(",".join(keys) == "colorblind,humans,players,seed,sound",
		"and nothing else is in the file: no game state, only the menu (keys %s)"
		% ", ".join(keys))
	# Put the shipped defaults back by hand, then let the UI read what it wrote: the
	# values have to come from the file, not from where they started.
	_set_menu_defaults(ui)
	ui._load_menu_settings()
	_check(int(ui.players_spin.value) == 5 and ui.humans_option.selected == 2
		and int(ui.seed_spin.value) == 777 and ui.sound_toggle.button_pressed
		and ui.colorblind_toggle.button_pressed,
		"loading put every remembered value back in its control (players %d, humans %d, "
		% [ui.players_spin.value, ui.humans_option.selected]
		+ "seed %d, sound %s, colorblind %s)"
		% [int(ui.seed_spin.value), ui.sound_toggle.button_pressed,
			ui.colorblind_toggle.button_pressed])
	_check(not ui.sound.muted,
		"and the remembered Sound switch reached the helper it belongs to")
	_check(ui.colorblind,
		"and the remembered Colorblind switch reached the palette it selects")
	# A file that is not a file: never parsed, so it prints no engine error, and it
	# changes nothing.
	_set_menu_defaults(ui)
	_write_settings("not a settings file at all {{{ \"unterminated")
	ui._load_menu_settings()
	_check(_menu_defaults_as_shown(ui),
		"a corrupt settings file leaves the menu on the values it had")
	# A file of the right shape with one value typed by hand that the parser cannot
	# read. This is the case the shape check exists for: `ConfigFile.load` prints
	# `ERROR: ConfigFile parse error ...` for a bare `seed=nine`, and a settings file
	# must not be able to fail a build, let alone the player's window. The whole file is
	# treated as one not-being-ours, so even its readable keys are left alone.
	_set_menu_defaults(ui)
	ui.players_spin.value = 6
	_write_settings("; Engine configuration file.\n[menu]\n\nplayers=7\nseed=nine\n")
	ui._load_menu_settings()
	_check(int(ui.players_spin.value) == 6,
		"an unreadable value refuses the whole file, not just its key (got %d)"
		% int(ui.players_spin.value))
	_check(int(ui.seed_spin.value) == 0, "and the unparseable seed is not applied either")
	# A file of the right shape whose values are unusable in other ways: out of range
	# clamps to what the control allows, and a value of the wrong type is no value.
	_set_menu_defaults(ui)
	_write_settings("; Engine configuration file.\n[menu]\n\nplayers=99\nhumans=42\n"
		+ "seed=\"abc\"\nsound=\"yes\"\ncolorblind=\"always\"\n")
	ui._load_menu_settings()
	_check(int(ui.players_spin.value) == 8,
		"a remembered seat count clamps to the seat limit (got %d)"
		% int(ui.players_spin.value))
	_check(ui.humans_option.selected == 3,
		"a remembered human count clamps to the last option (got %d)"
		% ui.humans_option.selected)
	_check(int(ui.seed_spin.value) == 0,
		"a seed of the wrong type is not a seed (got %d)" % int(ui.seed_spin.value))
	_check(not ui.sound_toggle.button_pressed,
		"a Sound value of the wrong type is not a switch")
	_check(not ui.colorblind_toggle.button_pressed and not ui.colorblind,
		"and neither is a Colorblind one: a word does not open the safe palette")
	# And the file being gone is not an error either: that is the first run again.
	_remove_scratch_settings()
	ui.players_spin.value = 6
	ui._load_menu_settings()
	_check(int(ui.players_spin.value) == 6,
		"an absent file changes nothing the player had set (got %d)"
		% int(ui.players_spin.value))
	_check(not FileAccess.file_exists(SCRATCH_SETTINGS),
		"and reading a missing file does not create one")
	# Leave the run the way the steps above expect it: muted, and on the table the
	# drive has been playing all along.
	_set_menu_defaults(ui)
	ui.bots_check.set_pressed_no_signal(true)
	ui._on_start()
	_remove_scratch_settings()


# ---------------------------------------------------------------- hotseat

func _hotseat_steps(ui) -> void:
	## The pass-and-play gate, driven the way an opponent would: a gate that is up
	## before the first card is dealt, READY pressed twice, a bust handing the device
	## over, an action parking the clock on a human mid-turn, and a bot turn between
	## two humans across a round boundary.
	##
	## README states the contract in one sentence — the table shows only the hand of
	## the player whose turn it is, and asks for a READY press every time the device
	## changes hands — so every check here reads what the table actually *rendered*
	## (which card faces exist, which note sits in the hand area, which buttons are
	## live, which score lines are blank) instead of the engine state, which would
	## have stayed correct no matter what the front end painted. That distinction is
	## the whole point: the gate lives in `main.gd` and nowhere else.
	_hotseat_handoff(ui)
	_hotseat_bust_cascade(ui)
	_hotseat_pending_action(ui)
	_hotseat_bot_interleave(ui)
	_hotseat_log_redaction(ui)
	# Back to the single-human menu the rest of the drive expects: `_on_start` honours
	# the retired bots switch above the Humans control, and `_restart` never touches
	# either, so the sound step that follows must find it pressed again.
	ui.bots_check.set_pressed_no_signal(true)
	ui.humans_option.select(0)
	ui.players_spin.value = SEATS


func _hotseat_handoff(ui) -> void:
	## A two-human table from START to the first turn of round 2: the gate has to be up
	## before the first card is dealt, one READY press has to let exactly one player
	## through, and pressing it twice must cost the table nothing.
	if not _start_hotseat(ui, HOTSEAT_SEATS, HOTSEAT_HUMANS, "the hand-off walk"):
		return
	var state = ui.state
	_check(ui._hotseat() and state.players[HUMAN].name == "Player 1"
		and state.players[1].name == "Player 2",
		"a two-human table is pass-and-play and names its seats 'Player 1..h'")
	# (1) START deals behind the gate: not even the first player sees a card yet.
	_check(ui._gate_on() and ui.shown_seat == HUMAN and ui.ready_button.visible
		and ui.pass_label.visible and ui.pass_label.text.contains("Player 1"),
		"the gate is up for the first human straight after START ('%s')"
		% ui.pass_label.text)
	_check(ui.hit_button.disabled and ui.stay_button.disabled,
		"HIT and STAY are dead while the gate is up")
	_check(_faces_in(ui.my_box).is_empty()
		and _note_in(ui.my_box).contains("hand hidden")
		and _note_in(ui.my_box).contains("Player 1"),
		"the hand area is cleared to a note naming the player, not filled with cards")
	_check(_blank_scores(ui),
		"no projected score, risk line or own-total line is read off a hidden hand")
	_check(_opponents_listed(ui) == ["Player 1", "Player 2"]
		and _row_faces(ui, "Player 1").is_empty()
		and _row_faces(ui, "Player 2").is_empty(),
		"on a table of humans only, a gated frame draws no card face at all (row %s)"
		% ", ".join(_opponents_listed(ui)))
	# (2) one READY press lets exactly that one player through.
	_force_row(ui, HUMAN, 4)
	ui._on_ready()
	_check(not ui._gate_on() and ui.shown_seat == state.current,
		"READY puts the seat that is on turn in the hand area")
	_check(_faces_in(ui.my_box) == ["4"] and _note_in(ui.my_box) == ""
		and _opponents_listed(ui) == ["Player 2"],
		"the revealed table holds that seat's own cards and nobody else's (faces %s)"
		% ", ".join(_faces_in(ui.my_box)))
	_check(not ui.hit_button.disabled and not ui.stay_button.disabled
		and not _blank_scores(ui),
		"and READY hands the turn over: both buttons live, score lines filled")
	# (3) a double press must neither skip a seat nor advance it twice.
	var before := _faces_in(ui.my_box)
	var deck_size: int = state.deck.size()
	ui._on_ready()
	ui._on_ready()
	_check(state.current == HUMAN and ui.shown_seat == HUMAN and not ui._gate_on()
		and not state.players[1].banked and not state.players[1].busted,
		"two stray READY presses are inert: still seat 1's turn, seat 2 untouched")
	_check(_faces_in(ui.my_box) == before and _note_in(ui.my_box) == ""
		and state.deck.size() == deck_size,
		"and a stray press draws nothing and re-hides nothing")
	# (4) seat 1 banks: the device changes hands, so the gate goes back up.
	ui._on_stay()
	_check(state.current == 1 and state.players[HUMAN].banked,
		"STAY ended seat 1's turn and moved the clock to Player 2")
	_check(ui._gate_on() and ui.pass_label.text.contains("Player 2")
		and _note_in(ui.my_box).contains("Player 2") and _blank_scores(ui)
		and ui.hit_button.disabled,
		"the incoming player is gated by name, with no hand and no scores")
	_check(_row_faces(ui, "Player 1").is_empty()
		and _row_status(ui, "Player 1").begins_with("banked"),
		"the seat that just banked is marked out and its row stays face down ('%s')"
		% _row_status(ui, "Player 1"))
	# (5) the last human banks too: a round end is not a change of hands.
	ui._on_ready()
	ui._on_stay()
	_check(state.phase == GameState.Phase.ROUND_END and not ui._gate_on()
		and ui.next_button.visible and not ui.ready_button.visible,
		"a round end disarms the gate and offers NEXT ROUND, not READY (phase %s)"
		% _phase(ui))
	# (6) and the next round opens behind a fresh gate, on a fresh table.
	ui._on_next_round()
	_check(state.round_number == 2 and state.current == 1 and ui._gate_on()
		and ui.shown_seat == 1,
		"round 2 opens gated on its dealer, Player 2 (current %d)" % state.current)
	_check(_faces_in(ui.my_box).is_empty() and _row_faces(ui, "Player 1").is_empty()
		and _blank_scores(ui) and _row_status(ui, "Player 1") == "in play"
		and ui.round_label.text == "Round 2",
		"nothing from round 1 is left on the table for round 2 (status '%s')"
		% _row_status(ui, "Player 1"))


func _hotseat_bust_cascade(ui) -> void:
	## Two humans who both bust in a row. A bust clears the row inside the engine, so
	## what this guards is the frame: the gated table must not be holding on to the
	## cards it showed the player a moment earlier, and the busted seat has to read as
	## out in the rivals row everybody can see.
	if not _start_hotseat(ui, HOTSEAT_SEATS, HOTSEAT_HUMANS, "the bust cascade"):
		return
	var state = ui.state
	_force_row(ui, HUMAN, 6)
	_stack(ui, Card.number(6))   # its twin on top of the deck: the next draw busts
	ui._on_ready()
	_check(_faces_in(ui.my_box) == ["6"],
		"the player about to bust is shown its own row (faces %s)"
		% ", ".join(_faces_in(ui.my_box)))
	ui._on_hit()
	_check(state.players[HUMAN].busted and not state.players[HUMAN].active
		and _row_status(ui, "Player 1") == "BUST",
		"the duplicate busted seat 1, took it out of the round and marked it out")
	_check(state.current == 1 and ui._gate_on() and ui.shown_seat == 1
		and ui.pass_label.text.contains("Player 2"),
		"the next human is gated by name before it sees anything")
	_check(_faces_in(ui.my_box).is_empty() and _row_faces(ui, "Player 1").is_empty()
		and _row_faces(ui, "Player 2").is_empty() and _blank_scores(ui),
		"the gated frame keeps no card face from the busted row, and shows no scores")
	# seat 2 busts immediately after: the round ends without a press to skip.
	_force_row(ui, 1, 11)
	_stack(ui, Card.number(11))
	ui._on_ready()
	_check(_faces_in(ui.my_box) == ["11"],
		"READY shows seat 2 its own row and only its own (the busted row reads '%s')"
		% _row_hidden(ui, "Player 1"))
	ui._on_hit()
	_check(state.players[1].busted and state.phase == GameState.Phase.ROUND_END,
		"the second bust ends the round (phase %s)" % _phase(ui))
	_check(not ui._gate_on() and not ui.ready_button.visible
		and _faces_in(ui.my_box).is_empty() and ui.next_button.visible,
		"a round end needs no READY press and leaves no hand on the table")
	ui._on_next_round()
	_check(ui._gate_on() and ui.shown_seat == 1 and _faces_in(ui.my_box).is_empty()
		and _row_faces(ui, "Player 1").is_empty()
		and _row_hidden(ui, "Player 2") == "hidden (%d)" % state.players[1].round_cards.size(),
		"round 2 re-gates both players behind a row-by-row fresh deal (rival '%s')"
		% _row_hidden(ui, "Player 1"))


func _hotseat_pending_action(ui) -> void:
	## An Anchor drawn on a human's own turn parks the clock on that seat in
	## ACTION_PENDING. The gate exists for a change of hands, so it must stay DOWN here
	## (a re-arm would lock the player out of their own pending action), the pending
	## seat must keep showing its own hand to itself, and it must not also be listed in
	## the rivals row — the duplicate-row fix of #27, asserted on a hotseat table where
	## the acting seat's row is hidden from everyone else.
	if not _start_hotseat(ui, HOTSEAT_SEATS, HOTSEAT_HUMANS, "the pending-action step"):
		return
	var state = ui.state
	_force_row(ui, HUMAN, 3)
	ui._on_ready()
	_stack(ui, Card.anchor())
	ui._on_hit()
	_check(state.phase == GameState.Phase.ACTION_PENDING and state.current == HUMAN
		and state.pending_action != null,
		"the Anchor is pending and the clock has not moved off seat 1")
	_check(not ui._gate_on() and ui.shown_seat == HUMAN and not ui.ready_button.visible
		and not ui.pass_label.visible,
		"a pending action does not gate the player still holding the device")
	_check(_faces_in(ui.my_box) == ["3"],
		"the pending player's own row stays on screen for itself (faces %s)"
		% ", ".join(_faces_in(ui.my_box)))
	_check(_opponents_listed(ui) == ["Player 2"] and _row_faces(ui, "Player 2").is_empty(),
		"the acting seat is not repeated in the rivals row, and its target stays face down")
	_check(ui.hit_button.disabled and ui.stay_button.disabled and _live_buttons(ui) >= 2
		and _valid_target(ui) == 1,
		"the turn is parked on the action: HIT/STAY dead, target and Drop built (%d)"
		% _live_buttons(ui))
	ui._on_action_target(1)
	_check(state.players[1].banked and state.phase == GameState.Phase.TURN
		and state.current == HUMAN and not ui._gate_on()
		and _faces_in(ui.my_box) == ["3"],
		"playing it banks the rival and leaves the human mid-turn, still looking at a hand")


func _hotseat_bot_interleave(ui) -> void:
	## Two humans with a bot between them and the round boundary, so one table crosses
	## every kind of hand-off: human→human (gate up), human→bot (gate down, nobody has
	## to press anything) and bot→human (gate up again).
	if not _start_hotseat(ui, SEATS, HOTSEAT_HUMANS, "the bot interleave"):
		return
	var state = ui.state
	_check(state.players[2].name == "Bot 1" and ui._is_bot(2) and not ui._is_bot(1),
		"a two-human three-seat table is Player 1, Player 2, Bot 1 ('%s')"
		% state.players[2].name)
	ui._on_ready()
	ui._on_stay()
	_check(ui._gate_on() and ui.shown_seat == 1,
		"the human-to-human hand-off goes through the gate")
	_force_row(ui, 1, 5)
	ui._on_ready()
	# Numbers only from here: a bot that cannot draw an Anchor or Squall hands the turn
	# over the way this step says it will, instead of banking the human out of it.
	_stack_deck(ui, [8, 1, 2, 3, 4, 6, 7, 10, 11, 12])
	ui._on_hit()
	_check(state.current == 2 and ui._is_bot(state.current),
		"Player 2's draw passed the clock to the bot (current %d)" % state.current)
	_check(not ui._gate_on() and ui.shown_seat == -1 and not ui.ready_button.visible
		and not ui.pass_label.visible and _faces_in(ui.my_box).is_empty()
		and ui.hit_button.disabled and ui.stay_button.disabled,
		"a bot turn needs no press: gate down, hand area empty, human buttons dead")
	_run_bots(ui)
	_check(state.current == 1 and ui._gate_on() and ui.shown_seat == 1
		and ui.pass_label.text.contains("Player 2"),
		"the gate re-arms when the bot hands back to a human seat (current %d)"
		% state.current)
	_check(_faces_in(ui.my_box).is_empty() and _blank_scores(ui)
		and _row_faces(ui, "Player 2").is_empty()
		and _row_hidden(ui, "Player 2") == "hidden (%d)" % state.players[1].round_cards.size()
		and _row_faces(ui, "Player 1").is_empty(),
		"the row Player 2 is building stays face down behind that gate ('%s')"
		% _row_hidden(ui, "Player 2"))
	_check(_row_faces(ui, "Bot 1").size() == state.players[2].round_cards.size(),
		"the bot's own hand is still open, gate or no gate (%d faces)"
		% _row_faces(ui, "Bot 1").size())
	ui._on_ready()
	_check(_faces_in(ui.my_box) == _card_names(state.players[1].round_cards)
		and not ui._gate_on() and not ui.hit_button.disabled,
		"READY hands the human its own row back, card for card")


func _hotseat_log_redaction(ui) -> void:
	## Pass-and-play privacy at the two places the record can leak a hidden hand: the
	## event-log panel and the one-line status flash. A gated frame must paint a hidden
	## seat's draw as "a card" while the engine's own log line keeps the face — the CLI
	## transcript is the contract, so redaction is render-only and re-derived every
	## frame. Bots and public scoreboard numbers stay verbatim; a multi-digit number
	## that merely *contains* the redacted card's digits must not be corrupted; and a
	## scripted press of HIT/STAY while the gate is up (fix (a)) must be inert. Every
	## check reads what the panel actually painted, not state.log, which never changes.
	if not _start_hotseat(ui, 3, 2, "the log-redaction walk"):
		return
	var state = ui.state
	# Player 1 (seat 0) draws a known face, then hands the device to Player 2, whose
	# gate re-arms the instant the draw is logged — the leak window.
	_force_row(ui, 0, 7)
	ui._on_ready()
	_stack(ui, Card.number(9))
	ui._on_hit()
	var last_log: String = state.log[state.log.size() - 1]
	_check(state.current == 1 and ui._gate_on(),
		"the draw ended seat 1 and gated seat 2 (current %d, gate %s)"
		% [state.current, ui._gate_on()])
	_check(last_log == "Player 1 draws 9",
		"the engine's own log line still carries the face ('%s')" % last_log)
	var painted := _panel_log_text(ui)
	_check(painted.has("Player 1 draws a card"),
		"the gated panel renders the hidden seat's draw without its face ('%s')"
		% ", ".join(painted))
	_check(not painted.has("Player 1 draws 9"),
		"the gated panel does not paint the hidden face ('%s')" % ", ".join(painted))
	# FIX (a): a scripted press of the turn handlers while gated must not act for seat 2.
	var deck_before: int = state.deck.size()
	var log_before: int = state.log.size()
	ui._on_hit()
	ui._on_stay()
	_check(state.deck.size() == deck_before and state.log.size() == log_before
		and state.current == 1 and not state.players[1].banked,
		"HIT/STAY called directly while the gate is up draw nothing, log nothing, bank nobody")
	# FIX (b): the draw's status flash must not stay up naming a hidden face either.
	_check(not ui.message_label.text.contains("9"),
		"the gated status line does not leak the hidden face ('%s')" % ui.message_label.text)
	# Once seat 2 is revealed (gate down) it is the seat on the clock, so the whole
	# panel — seat 1's finished draw included — returns to the public, verbatim text.
	ui._on_ready()
	_check(not ui._gate_on() and _panel_log_text(ui).has("Player 1 draws 9"),
		"the revealed frame paints seat 1's history verbatim again")
	# The mixed-number hazard and the verbatim-elsewhere rules, straight through the
	# renderer. Re-arm a gated frame by hand so these pure checks need no new deal.
	ui.shown_seat = 0
	ui.awaiting_ready = true
	var gotcha: String = ui._redact_log_line("Player 2 draws 4 — reaches 24")
	_check(gotcha == "Player 2 draws a card — reaches 24",
		"a redacted card face never corrupts an unrelated multi-digit number ('%s')" % gotcha)
	_check(ui._redact_log_line("Bot 1 draws 9") == "Bot 1 draws 9",
		"a bot's draw renders verbatim even while the gate is up")
	_check(ui._redact_log_line("Player 1 banks 4 (total 40)")
		== "Player 1 banks their round (total 40)",
		"a hidden seat's banked score is degraded but its public running total is kept")
	_check(ui._redact_log_line("Player 2 anchors Player 1 — forced to bank 12")
		== "Player 2 anchors Player 1 — forced to bank their round",
		"the round score an Anchor forced out of a hidden rival is degraded")


func _panel_log_text(ui) -> Array[String]:
	## The exact strings painted on the event-log panel right now, skipping the labels
	## a previous rebuild queued for deletion. Redaction is a render concern, so the
	## checks read this instead of `state.log`.
	var out: Array[String] = []
	for child in ui.log_box.get_children():
		if child.is_queued_for_deletion():
			continue
		var label := child as Label
		if label != null:
			out.append(label.text)
	return out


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


# ---------------------------------------------------------------- hotseat helpers
#
# These read the table the way the player does: which card faces were drawn, which
# note replaced them, which lines are blank and which buttons respond. The engine
# state underneath is already covered by the GUT suite.

func _start_hotseat(ui, seats: int, humans: int, what: String) -> bool:
	## Press START for a pass-and-play table. The retired bots switch has to be
	## *released* or `_on_start` forces one human seat, which would silently make the
	## whole hotseat block drive the single-player table (see main.gd `_on_start`).
	ui.bots_check.set_pressed_no_signal(false)
	ui.humans_option.select(humans - 1)
	ui.players_spin.value = seats
	ui.seed_spin.value = SEED
	ui._on_start()
	var ok: bool = ui.state != null and ui.state.round_number == 1 and ui.humans == humans
	_check(ok, "START built a %d-seat / %d-human hotseat table for %s (humans %d)"
		% [seats, humans, what, ui.humans])
	return ok


func _force_row(ui, i: int, value: int) -> void:
	## Put one known card on seat `i`'s row with no Parachute to eat it, so a step can
	## say which faces the player is about to be shown. Pair it with `_stack`, whose
	## twin on top of the deck forces the bust.
	ui.state.players[i].round_cards.clear()
	ui.state.players[i].round_cards.append(Card.number(value))
	ui.state.players[i].parachute_held = false


func _stack_deck(ui, values) -> void:
	## A known draw order for the rest of the round. `draw()` is `pop_back()`, so
	## appending reversed makes `values[0]` the next card (the pattern
	## `scripts/tools/capture_shots.gd` uses for its frames).
	ui.state.deck._cards.clear()
	for i in range(values.size() - 1, -1, -1):
		ui.state.deck._cards.append(Card.number(int(values[i])))


func _run_bots(ui) -> void:
	## Call the bot timer's callback until the clock leaves the bot seat or the round
	## ends — the same call `bot_timer.timeout` makes, so no wall-clock time is waited.
	var guard := 0
	while ui.state != null and ui._on_the_clock() and ui._is_bot(ui.state.current):
		guard += 1
		if guard > 60:
			_check(false, "the bot did not hand the turn over within 60 timer calls")
			return
		ui._on_bot_timer()


func _faces_in(box) -> Array[String]:
	## The card faces drawn directly inside one container the UI fills with
	## `make_card_view()` panels: the hand area, or a rival row's card box. A row that
	## is hidden instead holds a Label, so this returns nothing for it — which is the
	## whole difference the gate is supposed to make, and why the checks read the
	## render and not the state. `box` is untyped like the rest of the drive: the panel
	## comes off the untyped UI node and main.gd carries no class_name.
	var faces: Array[String] = []
	for child in box.get_children():
		if child.is_queued_for_deletion():
			continue  # the previous rebuild leaves the tree at the end of the frame
		var view := child as Control
		if view != null and view.tooltip_text != "":
			faces.append(view.tooltip_text)  # the display name `make_card_view` set
	return faces


func _note_in(box) -> String:
	## The text of the note `box` holds when it holds no cards ("" when it is full of
	## faces). `_rebuild_my_row` writes "[ hand hidden — X has not pressed READY ]".
	for child in box.get_children():
		if child.is_queued_for_deletion():
			continue
		var label := child as Label
		if label != null:
			return label.text
	return ""


func _row_body(ui, who: String) -> VBoxContainer:
	## The body of the rivals-row panel for seat `who` (name, total, status, card box),
	## or null when the row does not list that seat right now — which is how the UI
	## marks the one seat whose hand is in the area below.
	for child in ui.opponents_box.get_children():
		if child.is_queued_for_deletion():
			continue
		var panel := child as PanelContainer
		if panel == null:
			continue
		var body := panel.get_child(0) as VBoxContainer
		var name_label := body.get_child(0) as Label
		if name_label != null and name_label.text == who:
			return body
	return null


func _row_faces(ui, who: String) -> Array[String]:
	## The faces drawn under one rival's name line — empty when that row is face down.
	var faces: Array[String] = []
	var body := _row_body(ui, who)
	if body == null:
		return faces
	return _faces_in(body.get_child(3))


func _row_status(ui, who: String) -> String:
	## The status line of one rival's panel: "in play", "banked N" or "BUST".
	var body := _row_body(ui, who)
	if body == null:
		return ""
	var label := body.get_child(2) as Label
	return "" if label == null else label.text


func _row_hidden(ui, who: String) -> String:
	## The "hidden (n)" line of a face-down row ("" when the row is drawn face up).
	var body := _row_body(ui, who)
	if body == null:
		return ""
	var cards := body.get_child(3) as HBoxContainer
	if cards == null or cards.get_child_count() == 0:
		return ""
	var label := cards.get_child(0) as Label
	return "" if label == null else label.text


func _blank_scores(ui) -> bool:
	## True when every score line the UI owns is empty. While the gate is up,
	## `_refresh_center` returns before writing the projected score and bust risk, and
	## `_rebuild_my_row` clears the own-total line, so any of them filled is a number
	## read off a hand nobody has revealed yet.
	return ui.info_scores.text == "" and ui.risk_label.text == "" \
		and ui.my_score_label.text == ""


func _card_names(cards) -> Array[String]:
	## One engine row as the screen shows it: the display names, in row order. This is
	## what `_faces_in` has to match for the hand area to be that seat's own hand.
	var names: Array[String] = []
	for c in cards:
		names.append(c.display_name())
	return names


# ---------------------------------------------------------------- key injection


func _key(keycode: int, unicode: int) -> void:
	## Push a real key press and release into the Window, the way an OS delivers them.
	## `push_input` is the path the engine's own focus handling runs on, so the focused
	## control gets the same first refusal on the event that a player's press gives it,
	## and only what that leaves behind reaches the shortcut layer in `main.gd`. Calling
	## the handlers instead, as the rest of this driver does, would assert the routing
	## without ever testing the keyboard. `unicode` is the text a printable key carries
	## (0 for Enter, which carries none).
	var press := InputEventKey.new()
	press.keycode = keycode
	press.physical_keycode = keycode
	press.unicode = unicode
	press.pressed = true
	root.push_input(press)
	var release := InputEventKey.new()
	release.keycode = keycode
	release.physical_keycode = keycode
	release.pressed = false
	root.push_input(release)


func _button_by_text(node: Node, text: String) -> Button:
	## The first Button under `node` labelled `text`, or null. `main.gd` builds the menu
	## in code without naming its controls, so the label is how the driver reaches the
	## one the player reads.
	for child in node.get_children():
		var b := child as Button
		if b != null and b.text == text:
			return b
		var found := _button_by_text(child, text)
		if found != null:
			return found
	return null


# ---------------------------------------------------------------- settings fixtures


func _remove_scratch_settings() -> void:
	## Leave no settings file behind, which is the state a first run starts from. Called
	## before the scene is built (so `_ready()` sees a missing file) and again at the end
	## of the run. The player's own `user://overdraw.cfg` is never read or written.
	var dir := DirAccess.open("user://")
	if dir != null and dir.file_exists(SCRATCH_NAME):
		var err := dir.remove(SCRATCH_NAME)
		_check(err == OK, "the driver could remove its scratch settings file (%d)" % err)


func _write_settings(text: String) -> void:
	## Put a file at the scratch path without the UI's help. That is the only way to hand
	## it contents a player's disk might really hold: a half-written file, or one someone
	## opened in an editor and typed into.
	var f := FileAccess.open(SCRATCH_SETTINGS, FileAccess.WRITE)
	_check(f != null, "the driver could write the scratch settings file")
	if f != null:
		f.store_string(text)
		f.close()


func _set_menu_defaults(ui) -> void:
	## The values a first run shows, put back by hand. A settings check needs the controls
	## to be somewhere other than where a test file points, so that a value arriving in
	## one of them can only have come from the file.
	ui.players_spin.value = DEFAULT_PLAYERS
	ui.humans_option.select(0)
	ui.seed_spin.value = 0
	ui.sound_toggle.button_pressed = false
	ui.colorblind_toggle.button_pressed = false


func _menu_defaults_as_shown(ui) -> bool:
	## True when the five menu controls show the shipped defaults, none of them moved by
	## whatever was just read.
	return int(ui.players_spin.value) == DEFAULT_PLAYERS \
		and ui.humans_option.selected == 0 and int(ui.seed_spin.value) == 0 \
		and not ui.sound_toggle.button_pressed \
		and not ui.colorblind_toggle.button_pressed


func _check(ok: bool, what: String) -> void:
	_checks += 1
	if not ok:
		_fail(what)


func _fail(what: String) -> void:
	_failures += 1
	printerr("UI_SMOKE_FAIL: ", what)


func _finish() -> void:
	if _failures == 0:
		# The suffix says which tables this run drove: the single-human table of
		# `SEATS` seats, and the pass-and-play tables of `HOTSEAT_HUMANS` humans. The
		# marker word is what `tools/check.sh` stage 5 greps for, so it stays first and
		# alone, and the count is not hardcoded anywhere else.
		print("%s (%d checks, %d seats, seed %d, hotseat %d humans)"
			% [MARKER, _checks, SEATS, SEED, HOTSEAT_HUMANS])
		quit(0)
	else:
		# Deliberately not the MARKER string: the gate greps for it, and a run
		# that failed its own checks must never look like it printed it.
		printerr("ui_smoke: FAILED %d check(s)" % _failures)
		quit(1)

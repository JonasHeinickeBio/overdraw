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
	# Before `_sound_cues`, which unmutes the sound helper for the rest of the run:
	# the hotseat steps fire real transitions and must not start opening a device.
	_hotseat_steps(ui)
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

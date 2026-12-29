extends Control
## Overdraw main UI — builds the menu and the table entirely in code
## (one minimal scene file keeps the project robust headlessly).
##
## Local play: one human seat ("You") + bot seats. Bots play themselves
## with a short delay so turns are readable.

const BG := Color("#1b1e2b")
const PANEL := Color("#262a3d")
const ACCENT := Color("#d94f3d")
const TEXT := Color("#e8e4d8")
const DIM := Color("#9a9db0")

const CARD_COLORS := {
	Card.Kind.NUMBER: Color("#f4f1e6"),
	Card.Kind.BONUS: Color("#5b8dd9"),
	Card.Kind.MULTIPLIER: Color("#9b6dd9"),
	Card.Kind.ANCHOR: Color("#8a8f9e"),
	Card.Kind.SQUALL: Color("#d98e3d"),
	Card.Kind.PARACHUTE: Color("#5bb87a"),
}

var state: GameState = null
var menu: VBoxContainer
var table: Control
var round_label: Label
var deck_label: Label
var target_label: Label
var opponents_box: HBoxContainer
var info_name: Label
var info_scores: Label
var risk_label: Label
var message_label: Label
var action_box: HBoxContainer
var my_box: HBoxContainer
var my_score_label: Label
var hit_button: Button
var stay_button: Button
var next_button: Button
var log_box: VBoxContainer
var log_scroll: ScrollContainer
var last_log_index := 0
var bot_timer: Timer


func _ready() -> void:
	var bg := ColorRect.new()
	bg.color = BG
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	_build_menu()
	_build_table()
	table.visible = false
	_build_bot_timer()


# ---------------------------------------------------------------- menu

func _build_menu() -> void:
	menu = VBoxContainer.new()
	menu.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	menu.alignment = BoxContainer.ALIGNMENT_CENTER
	menu.add_theme_constant_override("separation", 14)
	add_child(menu)

	var center := CenterContainer.new()
	center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	menu.add_child(center)
	var inner := VBoxContainer.new()
	inner.add_theme_constant_override("separation", 14)
	center.add_child(inner)

	var title := Label.new()
	title.text = "O V E R D R A W"
	title.add_theme_font_size_override("font_size", 52)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	inner.add_child(title)

	var sub := Label.new()
	sub.text = "Collect unique numbers. Dodge duplicates. First to 200 wins."
	sub.add_theme_font_size_override("font_size", 16)
	sub.modulate = DIM
	sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	inner.add_child(sub)

	var opts := VBoxContainer.new()
	opts.add_theme_constant_override("separation", 8)
	inner.add_child(opts)

	opts.add_child(_labeled_row("Players", _spin(2, 8, 3)))
	players_spin = opts.get_child(opts.get_child_count() - 1).get_child(1)

	var bots_row := HBoxContainer.new()
	bots_row.add_child(_labeled_row("Fill remaining seats with bots", CheckBox.new()))
	bots_check = bots_row.get_child(0).get_child(1)
	opts.add_child(bots_row)

	opts.add_child(_labeled_row("Seed (0 = random)", _spin(0, 999999, 0)))
	seed_spin = opts.get_child(opts.get_child_count() - 1).get_child(1)

	var start := Button.new()
	start.text = "START"
	start.custom_minimum_size = Vector2(220, 48)
	start.pressed.connect(_on_start)
	inner.add_child(start)

	var rules := Button.new()
	rules.text = "How to play"
	rules.flat = true
	rules.pressed.connect(_show_rules)
	inner.add_child(rules)


var players_spin: SpinBox
var seed_spin: SpinBox
var bots_check: CheckBox


func _spin(min_v: int, max_v: int, val: int) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = min_v
	s.max_value = max_v
	s.value = val
	return s


func _labeled_row(text: String, ctrl: Control) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var l := Label.new()
	l.text = text
	l.custom_minimum_size = Vector2(260, 0)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	row.add_child(l)
	row.add_child(ctrl)
	return row


func _show_rules() -> void:
	message_label.text = (
		"Each round: everyone gets 1 card, then takes turns drawing (HIT) or banking (STAY).\n" +
		"Draw a number you already hold and you BUST — round lost (Parachute cancels one).\n" +
		"7 unique numbers = OVERDRAW: +15 bonus, keep playing.\n" +
		"Anchor forces a rival to bank. Squall forces a rival to draw 3. Score = (numbers+bonuses) x2? +15?.\n" +
		"First to %d points wins." % GameState.TARGET_SCORE)


func _on_start() -> void:
	var total := int(players_spin.value)
	var seed_val := int(seed_spin.value)
	var names: Array[String] = []
	names.append("You")
	# Bot numbers come from a counter, not from the seat index, so the UI labels
	# its bots "Bot 1..N" exactly like the CLI's `new` does (cli.gd `_cmd_new`).
	# Seat 0 is always the local player here, so the two spellings agreed by
	# accident before; tying the label to the count keeps it that way.
	var bot_number := 0
	for i in range(1, total):
		if bots_check.button_pressed:
			bot_number += 1
			names.append("Bot %d" % bot_number)
		else:
			names.append("Player %d" % (i + 1))
	state = GameState.new()
	state.start_game(names, seed_val)
	last_log_index = 0
	menu.visible = false
	table.visible = true
	refresh()
	_maybe_schedule_bot()


# ---------------------------------------------------------------- table

func _build_table() -> void:
	table = VBoxContainer.new()
	table.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	table.add_theme_constant_override("separation", 8)
	add_child(table)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	table.add_child(margin)
	table = margin  # reparent subsequent builds under the margin

	var top := HBoxContainer.new()
	table.add_child(top)
	round_label = Label.new()
	deck_label = Label.new()
	target_label = Label.new()
	target_label.text = "TARGET: %d" % GameState.TARGET_SCORE
	target_label.modulate = ACCENT
	for l in [round_label, deck_label, target_label]:
		l.add_theme_font_size_override("font_size", 18)
		top.add_child(l)
	top.add_child(Control.new())  # spacer

	opponents_box = HBoxContainer.new()
	opponents_box.add_theme_constant_override("separation", 10)
	opponents_box.size_flags_vertical = Control.SIZE_EXPAND_FILL
	table.add_child(opponents_box)

	var middle := HBoxContainer.new()
	middle.add_theme_constant_override("separation", 12)
	table.add_child(middle)

	var center_panel := PanelContainer.new()
	center_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	middle.add_child(center_panel)
	var center := VBoxContainer.new()
	center.add_theme_constant_override("separation", 8)
	center_panel.add_child(center)

	info_name = Label.new()
	info_name.add_theme_font_size_override("font_size", 24)
	center.add_child(info_name)
	info_scores = Label.new()
	info_scores.add_theme_font_size_override("font_size", 16)
	center.add_child(info_scores)
	risk_label = Label.new()
	risk_label.add_theme_font_size_override("font_size", 16)
	risk_label.modulate = Color("#d98e3d")
	center.add_child(risk_label)

	message_label = Label.new()
	message_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	message_label.add_theme_font_size_override("font_size", 15)
	message_label.modulate = DIM
	message_label.custom_minimum_size = Vector2(0, 60)
	center.add_child(message_label)

	action_box = HBoxContainer.new()
	action_box.add_theme_constant_override("separation", 8)
	center.add_child(action_box)

	log_scroll = ScrollContainer.new()
	log_scroll.custom_minimum_size = Vector2(320, 0)
	log_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	middle.add_child(log_scroll)
	log_box = VBoxContainer.new()
	log_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	log_scroll.add_child(log_box)
	var log_title := Label.new()
	log_title.text = "LOG"
	log_title.modulate = DIM

	var my_panel := PanelContainer.new()
	table.add_child(my_panel)
	var my_row := HBoxContainer.new()
	my_row.add_theme_constant_override("separation", 6)
	my_panel.add_child(my_row)
	my_box = my_row
	my_score_label = Label.new()
	my_score_label.add_theme_font_size_override("font_size", 18)
	my_row.add_child(my_score_label)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 10)
	table.add_child(buttons)
	hit_button = _big_button("HIT (draw)", Color("#5bb87a"))
	stay_button = _big_button("STAY (bank)", Color("#5b8dd9"))
	next_button = _big_button("NEXT ROUND", ACCENT)
	next_button.visible = false
	hit_button.pressed.connect(_on_hit)
	stay_button.pressed.connect(_on_stay)
	next_button.pressed.connect(_on_next_round)
	buttons.add_child(hit_button)
	buttons.add_child(stay_button)
	buttons.add_child(next_button)


func _big_button(text: String, color: Color) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(180, 44)
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.corner_radius_top_left = 8
	sb.corner_radius_top_right = 8
	sb.corner_radius_bottom_left = 8
	sb.corner_radius_bottom_right = 8
	b.add_theme_stylebox_override("normal", sb)
	return b


func _build_bot_timer() -> void:
	bot_timer = Timer.new()
	bot_timer.one_shot = true
	bot_timer.wait_time = 0.7
	bot_timer.timeout.connect(_on_bot_timer)
	add_child(bot_timer)


# ---------------------------------------------------------------- card views

func make_card_view(c: Card, small := false) -> PanelContainer:
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = CARD_COLORS.get(c.kind, PANEL)
	sb.corner_radius_top_left = 6
	sb.corner_radius_top_right = 6
	sb.corner_radius_bottom_left = 6
	sb.corner_radius_bottom_right = 6
	sb.content_margin_left = 6.0
	sb.content_margin_right = 6.0
	sb.content_margin_top = 4.0
	sb.content_margin_bottom = 4.0
	panel.add_theme_stylebox_override("panel", sb)
	var l := Label.new()
	l.text = c.display_name()
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.add_theme_font_size_override("font_size", 20 if not small else 13)
	l.add_theme_color_override("font_color", Color("#1b1e2b") if c.kind != Card.Kind.MULTIPLIER else Color("#ffffff"))
	if c.kind == Card.Kind.BONUS:
		l.add_theme_color_override("font_color", Color("#ffffff"))
	panel.add_child(l)
	panel.custom_minimum_size = Vector2(52, 72) if not small else Vector2(34, 48)
	panel.tooltip_text = c.display_name()
	return panel


# ---------------------------------------------------------------- refresh

func refresh() -> void:
	if state == null:
		return
	round_label.text = "Round %d" % state.round_number
	deck_label.text = "Deck: %d" % state.deck.size()
	_sync_log()
	_rebuild_opponents()
	_refresh_center()
	_rebuild_my_row()
	var human_turn := state.phase == GameState.Phase.TURN and not _is_bot(state.current)
	hit_button.disabled = not human_turn
	stay_button.disabled = not human_turn
	next_button.visible = state.phase == GameState.Phase.ROUND_END
	if state.phase == GameState.Phase.GAME_OVER:
		message_label.text = "*** %s WINS with %d! ***" % [
			state.players[state.winner].name, state.players[state.winner].total_score]


func _rebuild_opponents() -> void:
	for child in opponents_box.get_children():
		child.queue_free()
	for i in range(state.players.size()):
		if i == state.current and state.phase == GameState.Phase.TURN:
			continue  # current player is shown in the bottom row
		var panel := _player_panel(i)
		opponents_box.add_child(panel)


func _player_panel(i: int) -> PanelContainer:
	var p := state.players[i]
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = PANEL
	sb.corner_radius_top_left = 8
	sb.corner_radius_top_right = 8
	sb.corner_radius_bottom_left = 8
	sb.corner_radius_bottom_right = 8
	panel.add_theme_stylebox_override("panel", sb)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 4)
	panel.add_child(v)
	var name_l := Label.new()
	# Seat 0 is already named "You", so the marker only earns its place when the
	# seat has a different name — otherwise the panel read "You  (you)".
	name_l.text = p.name + ("  (you)" if i == 0 and p.name != "You" else "")
	name_l.add_theme_font_size_override("font_size", 15)
	v.add_child(name_l)
	var score_l := Label.new()
	score_l.text = "Total %d" % p.total_score
	score_l.add_theme_font_size_override("font_size", 13)
	score_l.modulate = ACCENT
	v.add_child(score_l)
	var status_l := Label.new()
	var status := p.status_text()
	if p.parachute_held:
		status += " +parachute"
	if p.overdraw:
		status += " +OVERDRAW"
	status_l.text = status
	status_l.add_theme_font_size_override("font_size", 12)
	status_l.modulate = ACCENT if p.busted else (Color("#5bb87a") if p.banked else DIM)
	v.add_child(status_l)
	var cards := HBoxContainer.new()
	cards.add_theme_constant_override("separation", 3)
	for c in p.round_cards:
		cards.add_child(make_card_view(c, true))
	v.add_child(cards)
	return panel


func _refresh_center() -> void:
	# clear old action buttons
	for child in action_box.get_children():
		child.queue_free()
	if state.phase == GameState.Phase.GAME_OVER:
		info_name.text = "Game over"
		info_scores.text = ""
		risk_label.text = ""
		return
	var idx := state.current
	var p := state.players[idx]
	info_name.text = "%s's turn" % p.name if state.phase == GameState.Phase.TURN else "Round %d" % state.round_number
	info_scores.text = "Total %d   |   round so far: %d" % [p.total_score, state.projected_score(idx)]
	risk_label.text = "Bust risk on next draw: %.0f%%" % (state.bust_probability(idx) * 100.0)
	if state.phase == GameState.Phase.ACTION_PENDING and not _is_bot(idx):
		var card: Card = state.pending_action
		var prompt := Label.new()
		prompt.text = "Play %s on:" % card.display_name()
		prompt.add_theme_font_size_override("font_size", 15)
		action_box.add_child(prompt)
		for i in range(state.players.size()):
			var t := state.players[i]
			if i == idx or not t.active or t.banked or t.busted:
				continue
			var b := Button.new()
			b.text = t.name
			b.pressed.connect(_on_action_target.bind(i))
			action_box.add_child(b)
		var drop := Button.new()
		drop.text = "Drop"
		drop.pressed.connect(_on_drop)
		action_box.add_child(drop)


func _rebuild_my_row() -> void:
	for child in my_box.get_children():
		child.queue_free()
	var idx := state.current if state.phase != GameState.Phase.ROUND_END else _last_scorer()
	var p := state.players[idx]
	for c in p.round_cards:
		my_box.add_child(make_card_view(c))
	my_score_label.text = "   %s — round %d / total %d" % [p.name, state.projected_score(idx), p.total_score]


func _last_scorer() -> int:
	var best := 0
	var best_score := -1
	for i in range(state.players.size()):
		if not state.players[i].busted and state.players[i].round_score() > best_score:
			best_score = state.players[i].round_score()
			best = i
	return best


func _sync_log() -> void:
	if last_log_index > state.log.size():
		last_log_index = 0
		for child in log_box.get_children():
			child.queue_free()
	while last_log_index < state.log.size():
		var l := Label.new()
		l.text = state.log[last_log_index]
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.add_theme_font_size_override("font_size", 12)
		l.modulate = TEXT if not state.log[last_log_index].begins_with("---") else ACCENT
		log_box.add_child(l)
		last_log_index += 1
	log_scroll.scroll_horizontal = 0


# ---------------------------------------------------------------- input

func _on_hit() -> void:
	if state.phase != GameState.Phase.TURN:
		return
	# hit() hands the turn over, so keep the drawing seat's name.
	var actor := state.players[state.current]
	var r := state.hit()
	var c: Card = r["card"]
	if c == null:
		message_label.text = "%s: the deck is exhausted." % actor.name
	elif r["busted"]:
		message_label.text = "%s drew %s — BUST!" % [actor.name, c.display_name()]
	elif r["survived_parachute"]:
		message_label.text = "Parachute saves %s from %s!" % [actor.name, c.display_name()]
	elif r["overdraw"]:
		message_label.text = "OVERDRAW! +%d bonus locked in." % Card.OVERDRAW_BONUS
	else:
		message_label.text = "Drew %s." % c.display_name()
	refresh()
	_maybe_schedule_bot()


func _on_stay() -> void:
	if state.phase != GameState.Phase.TURN:
		return
	var p := state.players[state.current]
	state.stay()
	message_label.text = "%s banks %d." % [p.name, p.round_score()]
	refresh()
	_maybe_schedule_bot()


func _on_action_target(i: int) -> void:
	if state.phase != GameState.Phase.ACTION_PENDING:
		return
	state.use_action_on(i)
	message_label.text = "%s targeted %s." % [state.players[state.current].name, state.players[i].name]
	refresh()
	_maybe_schedule_bot()


func _on_drop() -> void:
	if state.phase != GameState.Phase.ACTION_PENDING:
		return
	state.discard_action()
	refresh()
	_maybe_schedule_bot()


func _on_next_round() -> void:
	state.next_round()
	message_label.text = "Round %d begins." % state.round_number
	refresh()
	_maybe_schedule_bot()


# ---------------------------------------------------------------- bots

func _is_bot(i: int) -> bool:
	return state.players[i].name.begins_with("Bot")


func _maybe_schedule_bot() -> void:
	if state.phase == GameState.Phase.TURN and _is_bot(state.current):
		bot_timer.start()
	elif state.phase == GameState.Phase.ACTION_PENDING and _is_bot(state.current):
		bot_timer.start()


func _on_bot_timer() -> void:
	if state == null:
		return
	match state.phase:
		GameState.Phase.TURN:
			var bot := _bot_for(state.current)
			if bot.decide_hit(state, state.current):
				# hit() hands the turn over, so keep the drawing seat's name.
				var actor := state.players[state.current]
				var r := state.hit()
				var c: Card = r["card"]
				if c == null:
					message_label.text = "%s: the deck is exhausted." % actor.name
				else:
					message_label.text = "%s drew %s%s" % [
						actor.name, c.display_name(),
						" — BUST!" if r["busted"] else ("  (OVERDRAW!)" if r["overdraw"] else "")]
			else:
				var p := state.players[state.current]
				state.stay()
				message_label.text = "%s stays with %d." % [p.name, p.round_score()]
		GameState.Phase.ACTION_PENDING:
			var card: Card = state.pending_action
			var target := Bot.choose_action_target(state, state.current)
			if target >= 0:
				state.use_action_on(target)
				message_label.text = "%s plays %s on %s!" % [
					state.players[state.current].name, card.display_name(), state.players[target].name]
			else:
				state.discard_action()
				message_label.text = "%s drops the %s." % [state.players[state.current].name, card.display_name()]
	refresh()
	_maybe_schedule_bot()


func _bot_for(idx: int) -> Bot:
	var profiles := [Bot.Profile.RECKLESS, Bot.Profile.BALANCED, Bot.Profile.CAUTIOUS]
	return Bot.from_profile(profiles[idx % profiles.size()])
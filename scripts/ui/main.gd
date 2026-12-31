extends Control
## Overdraw main UI — builds the menu and the table entirely in code
## (one minimal scene file keeps the project robust headlessly).
##
## Local play: one human seat ("You") + bot seats. Bots play themselves
## with a short delay so turns are readable.
##
## Hotseat (pass-and-play): 2-4 human seats share this device. The table only
## ever shows the hand of the human whose turn it is, and every change of hands
## goes through a "Pass to Player N / READY" gate so the next player cannot see
## the previous one's cards. While that gate is up the log panel and the one-line
## status are redacted too: a hidden seat's card faces print as "a card" and the
## numbers that would name its hand are degraded to words, so the record of the
## last turn cannot be read over the barrier. Bots are unaffected and play
## themselves; the engine log itself is never edited (docs/RULES.md §9).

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

## The card faces for the colourblind-safe palette the menu's Colorblind switch opts
## into: six of the eight Okabe-Ito colours, the qualitative set designed to stay
## separated under deuteranopia and protanopia (Okabe & Ito 2008).
##
## They are checked rather than assumed. Simulating each face through the Vienot,
## Brettel & Mollon 1999 dichromacy transforms and measuring the worst pair in CIE76
## `delta-E`: 24.9 under deuteranopia and 24.8 under protanopia, at which point the
## closest two kinds are `BONUS` sky and `MULTIPLIER` blue. The palette above scores
## 2.2 for that same pair under deuteranopia — `#5b8dd9` and `#9b6dd9` are the same
## colour to a deuteranope — which is the defect this set exists to fix.
##
## Two colours per pair is not the whole of the safety: see `CARD_MARKS`, which gives
## every kind a shape as well. `NUMBER` keeps the paper face it has always had; the
## digits are what names a number card, and a plain face is the marker for it.
const CARD_COLORS_CB := {
	Card.Kind.NUMBER: Color("#f4f1e6"),  # paper, as shipped
	Card.Kind.BONUS: Color("#56B4E9"),  # sky blue
	Card.Kind.MULTIPLIER: Color("#0072B2"),  # blue
	Card.Kind.ANCHOR: Color("#F0E442"),  # yellow
	Card.Kind.SQUALL: Color("#D55E00"),  # vermillion
	Card.Kind.PARACHUTE: Color("#009E73"),  # bluish green
}

## The non-colour marker for each kind, drawn by `CardKindMark` over the card face
## while `CARD_COLORS_CB` is in use, and the reason the palette above is a support and
## not the only cue: a triangle, a diamond, a square and a disc are told apart with no
## colour vision at all. `NUMBER` is absent from this dict on purpose — its face is its
## digits, so the absence of a marker names it.
const CARD_MARKS := {
	Card.Kind.BONUS: CardKindMark.Shape.TRIANGLE,
	Card.Kind.MULTIPLIER: CardKindMark.Shape.DIAMOND,
	Card.Kind.ANCHOR: CardKindMark.Shape.SQUARE,
	Card.Kind.SQUALL: CardKindMark.Shape.DISC,
	Card.Kind.PARACHUTE: CardKindMark.Shape.CROSS,
}

## The headless agent CLI.  This frontend needs it for exactly one decision — the
## moment it should not build an interface at all — because an exported binary can
## only take commands here (`-s/--script` is editor-only since Godot 4.6).  See
## scripts/cli/cli_runner.gd for the route and scripts/cli/cli_session.gd for the
## engine it shares with the in-repo `./overdraw` wrapper.
const CliRunner := preload("res://scripts/cli/cli_runner.gd")

var state: GameState = null
var menu: VBoxContainer
## The stacked menu body (title, options, START, "How to play"), hidden while the
## rules card is up. A member so `_show_rules`/`_hide_rules` can swap the two.
var menu_center: CenterContainer
## The rules card the menu's "How to play" button shows. It lives in the menu
## layer (`center`, the CenterContainer that stacks the menu), never in the table's
## `message_label`: that label is inside `table_root`, which is hidden while the
## menu is up, so writing the rules there painted nothing at all.
var rules_panel: PanelContainer
var rules_label: Label
var rules_close: Button
## The table layer is two nodes and the members name them separately: `table_root`
## is the full-screen container that is shown and hidden as a layer, `table` is the
## inner VBox that owns the five rows and is what every rebuild adds children to.
## Hiding `table` instead of `table_root` left the full-screen parent visible over
## the menu, and a visible Container is a hit for `Viewport::_gui_find_control_at_pos`
## even at its default MOUSE_FILTER_PASS — so it swallowed every menu click (#20).
var table_root: Control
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
var humans_option: OptionButton
var pass_label: Label
var ready_button: Button

# Sound (optional, muted by default): the generator plus the one node it needs to
# make noise, and the menu switch that flips it. See scripts/ui/sound.gd.
var sound: UiSound
var sound_player: AudioStreamPlayer
var sound_toggle: CheckBox
var win_sound_played := false

# The colourblind-safe card palette, and the menu switch that opts into it. Off means
# `CARD_COLORS` and no corner marker: the faces every screenshot of this game shows.
var colorblind := false
var colorblind_toggle: CheckBox

# Hotseat model: how many of the seats are played on this device (1 = the
# single-human table the UI shipped with), which seat's hand is on screen, and
# whether the next human still has to press READY.
var humans := 1
var shown_seat := -1
var awaiting_ready := false


func _ready() -> void:
	# The agent CLI has to be served before anything is built: an exported binary
	# cannot be handed `-s res://scripts/cli/cli.gd` any more (Godot 4.6 demoted
	# --script to editor builds), so this scene is where a shipped `overdraw.x86_64`
	# takes commands.  `cli_requested` is only ever true for an exported build that
	# was actually given CLI arguments; the runner prints the session and ends the
	# process, and this returns without touching the GUI (scripts/cli/cli_runner.gd).
	if CliRunner.cli_requested():
		add_child(CliRunner.new())
		return
	var bg := ColorRect.new()
	bg.color = BG
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	_build_menu()
	_build_table()
	# The layer is hidden as a whole: `table_root`, because `table` is only its
	# content node and hiding that would leave the full-screen parent on top of the
	# menu (see the member docs above, and issue #20).
	table_root.visible = false
	_build_bot_timer()
	sound = _build_sound(bg)
	# Last, so a remembered "sound on" can reach the helper it belongs to.
	_load_menu_settings()


# ---------------------------------------------------------------- menu

func _build_menu() -> void:
	menu = VBoxContainer.new()
	menu.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	menu.alignment = BoxContainer.ALIGNMENT_CENTER
	menu.add_theme_constant_override("separation", 14)
	add_child(menu)

	menu_center = CenterContainer.new()
	menu_center.size_flags_vertical = Control.SIZE_EXPAND_FILL
	menu.add_child(menu_center)
	var inner := VBoxContainer.new()
	inner.add_theme_constant_override("separation", 14)
	menu_center.add_child(inner)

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

	opts.add_child(_labeled_row("Humans", _humans_option()))
	humans_option = opts.get_child(opts.get_child_count() - 1).get_child(1)

	opts.add_child(_labeled_row("Seed (0 = random)", _spin(0, 999999, 0)))
	seed_spin = opts.get_child(opts.get_child_count() - 1).get_child(1)

	opts.add_child(_labeled_row("Sound", _sound_toggle()))
	sound_toggle = opts.get_child(opts.get_child_count() - 1).get_child(1)

	opts.add_child(_labeled_row("Colorblind", _colorblind_toggle()))
	colorblind_toggle = opts.get_child(opts.get_child_count() - 1).get_child(1)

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

	_build_rules_card()


## The rules card, built inside the menu layer and hidden until "How to play" is
## pressed. It cannot be the table's `message_label`: that label lives under
## `table_root`, which `_ready()` hides while the menu is up, so writing the rules
## there changed no pixels at all (found by the web click gate). Hiding the menu
## body and showing this card keeps the swap inside one layer, so the table layer
## stays hidden and the root's four children (`tests/test_ui_picking.gd`) are
## unchanged.
func _build_rules_card() -> void:
	rules_panel = PanelContainer.new()
	rules_panel.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	rules_panel.custom_minimum_size = Vector2(760, 0)
	var sb := StyleBoxFlat.new()
	sb.bg_color = PANEL
	sb.corner_radius_top_left = 10
	sb.corner_radius_top_right = 10
	sb.corner_radius_bottom_left = 10
	sb.corner_radius_bottom_right = 10
	sb.content_margin_left = 24.0
	sb.content_margin_right = 24.0
	sb.content_margin_top = 20.0
	sb.content_margin_bottom = 20.0
	rules_panel.add_theme_stylebox_override("panel", sb)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 12)
	rules_panel.add_child(box)

	var head := Label.new()
	head.text = "HOW TO PLAY"
	head.add_theme_font_size_override("font_size", 26)
	head.modulate = ACCENT
	head.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	box.add_child(head)

	rules_label = Label.new()
	rules_label.text = _rules_text()
	rules_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rules_label.add_theme_font_size_override("font_size", 16)
	rules_label.modulate = TEXT
	rules_label.custom_minimum_size = Vector2(700, 0)
	box.add_child(rules_label)

	rules_close = Button.new()
	rules_close.text = "Close"
	rules_close.custom_minimum_size = Vector2(160, 40)
	rules_close.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	rules_close.pressed.connect(_hide_rules)
	box.add_child(rules_close)

	rules_panel.visible = false
	menu.add_child(rules_panel)


## The rules the card shows. The short form of `docs/RULES.md`, which stays the
## full rulebook; the target line reads `GameState.TARGET_SCORE` rather than a
## literal so the card cannot drift from the engine.
func _rules_text() -> String:
	return (
		"Each round: everyone gets 1 card, then takes turns drawing (HIT) or banking (STAY).\n" +
		"Draw a number you already hold and you BUST — round lost (Parachute cancels one).\n" +
		"7 unique numbers = OVERDRAW: +15 bonus, keep playing.\n" +
		"Anchor forces a rival to bank. Squall forces a rival to draw 3. Score = (numbers+bonuses) x2? +15?.\n" +
		"First to %d points wins." % GameState.TARGET_SCORE)


## The handler the menu's "How to play" button is wired to: show the card, and hide
## the menu body it replaces. The card is a child of the menu layer, so the table
## layer stays hidden throughout — the old handler wrote this text into
## `message_label`, inside that hidden layer, so the click changed no pixels.
func _show_rules() -> void:
	menu_center.visible = false
	rules_panel.visible = true


## The handler the card's Close button is wired to: the menu exactly as it was.
func _hide_rules() -> void:
	rules_panel.visible = false
	menu_center.visible = true


var players_spin: SpinBox
var seed_spin: SpinBox
## Retired "fill remaining seats with bots" switch. The Humans OptionButton is
## what the menu shows now; this control stays out of the layout as the legacy
## single-human switch, and `scripts/tools/ui_smoke.gd` still presses it before
## START, so `_on_start` keeps honouring it: pressed means one human seat.
var bots_check: CheckBox = CheckBox.new()


func _spin(min_v: int, max_v: int, val: int) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = min_v
	s.max_value = max_v
	s.value = val
	return s


func _humans_option() -> OptionButton:
	var o := OptionButton.new()
	o.add_item("1 (vs bots)")
	o.add_item("2")
	o.add_item("3")
	o.add_item("4")
	o.select(0)
	return o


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


## The menu's "Sound" switch. Unchecked by default — sound is opt-in, so a first
## run (and the headless gate) never opens an audio device.
func _sound_toggle() -> CheckBox:
	var c := CheckBox.new()
	c.button_pressed = false
	c.toggled.connect(_on_sound_toggled)
	return c


func _on_sound_toggled(on: bool) -> void:
	if sound != null:
		sound.muted = not on


## The menu's "Colorblind" switch. Unchecked by default, exactly like the Sound row:
## the safe palette is opt-in, so a first run draws the card faces it has always drawn.
func _colorblind_toggle() -> CheckBox:
	var c := CheckBox.new()
	c.button_pressed = false
	c.toggled.connect(_on_colorblind_toggled)
	return c


## The handler that press is wired to. The palette is read while building a card face,
## so a table already on screen has to be redrawn: `refresh()` rebuilds every face
## through `make_card_view()`, which is the same call a state change makes.
func _on_colorblind_toggled(on: bool) -> void:
	colorblind = on
	if state != null:
		refresh()


func _on_start() -> void:
	var total := int(players_spin.value)
	var seed_val := int(seed_spin.value)
	# The legacy switch wins over the OptionButton, so the headless smoke driver
	# (which presses it) always gets the single-human table it asserts on.
	humans = 1 if bots_check.button_pressed else humans_option.selected + 1
	humans = clampi(humans, 1, total)
	_save_menu_settings()
	shown_seat = -1
	awaiting_ready = false
	win_sound_played = false
	state = GameState.new()
	state.start_game(seat_names(total, humans), seed_val)
	# Rewind the log panel with the game: `_sync_log` appends from `last_log_index`,
	# so without clearing it a second START would leave the previous game's lines
	# above the new ones.
	last_log_index = 0
	for child in log_box.get_children():
		child.queue_free()
	# A new game starts with nothing to report: the message line is not part of
	# `refresh()`, so without this the previous game's last line ("*** X WINS ***")
	# stayed on screen behind the fresh table.
	message_label.text = ""
	# Same reason for the menu's own state: START is only reachable with the menu
	# showing, so the rules card is closed here — and if the card was left open by
	# a driver that presses handlers, the menu body comes back for the next game.
	_hide_rules()
	menu.visible = false
	table_root.visible = true
	refresh()
	_maybe_schedule_bot()


## Seat names for a table of `total` seats with `humans` of them played on this
## device, in pass-and-play order. Pure so tests/test_hotseat_ui.gd can pin it:
## one human is today's single-player spelling ("You" + bots), two or more are
## "Player 1..h" and bots fill what is left. Bot numbers are counted, not taken
## from the seat index, so the labels match the CLI's `new` (cli.gd `_cmd_new`).
static func seat_names(total: int, humans: int) -> Array[String]:
	var names: Array[String] = []
	var h := clampi(humans, 1, total)
	var bot_number := 0
	for i in range(total):
		if i >= h:
			bot_number += 1
			names.append("Bot %d" % bot_number)
		else:
			names.append("You" if i == 0 and h == 1 else "Player %d" % (i + 1))
	return names


# ---------------------------------------------------------------- table

func _build_table() -> void:
	# The table is a MarginContainer whose only child is one VBoxContainer: the
	# five rows below (top bar, opponents, middle, hand, buttons) are stacked by
	# that VBox. They cannot be children of the margin directly — a
	# MarginContainer positions *every* child at the same rect, so all five would
	# overlap in one minimum-height band at the top of the window.
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 16)
	margin.add_theme_constant_override("margin_right", 16)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	# `table_root` is the full-screen root-child layer, so it must never be a hit
	# for mouse picking even for the frames in which it is visible and empty:
	# MOUSE_FILTER_PASS (a Container's default) still counts as a hit for
	# `Viewport::_gui_find_control_at_pos`, which is what made issue #20 possible.
	# IGNORE on a container does not disable its children — the hit-test descends
	# into them first — so the table's own buttons keep working.
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(margin)
	table_root = margin

	table = VBoxContainer.new()
	table.add_theme_constant_override("separation", 8)
	table.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	table.size_flags_vertical = Control.SIZE_EXPAND_FILL
	margin.add_child(table)

	var top := HBoxContainer.new()
	top.add_theme_constant_override("separation", 16)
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
	table.add_child(opponents_box)

	var middle := HBoxContainer.new()
	middle.add_theme_constant_override("separation", 12)
	# The rivals row keeps its natural height and this row takes the slack, so the
	# centre panel and the log — the two parts that read better with room — are
	# what grows. (These flags did nothing while the rows shared the margin's rect.)
	middle.size_flags_vertical = Control.SIZE_EXPAND_FILL
	table.add_child(middle)

	var center_panel := PanelContainer.new()
	center_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	middle.add_child(center_panel)
	var center := VBoxContainer.new()
	center.add_theme_constant_override("separation", 8)
	center_panel.add_child(center)

	# Pass-and-play banner: the biggest line on the table when the device has to
	# change hands. Hidden outside hotseat, so the single-human table is unchanged.
	pass_label = Label.new()
	pass_label.add_theme_font_size_override("font_size", 30)
	pass_label.modulate = ACCENT
	pass_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	pass_label.visible = false
	center.add_child(pass_label)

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

	var my_panel := PanelContainer.new()
	table.add_child(my_panel)
	var my_row := HBoxContainer.new()
	my_row.add_theme_constant_override("separation", 6)
	my_panel.add_child(my_row)
	# The hand is rebuilt on every refresh and the total line beside it is not, so
	# they are siblings: `my_box` holds exactly what _rebuild_my_row() owns and
	# frees. Putting the label in there used to free a member the row keeps.
	my_box = HBoxContainer.new()
	my_box.add_theme_constant_override("separation", 6)
	my_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	my_row.add_child(my_box)
	my_score_label = Label.new()
	my_score_label.add_theme_font_size_override("font_size", 18)
	my_row.add_child(my_score_label)

	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 10)
	table.add_child(buttons)
	hit_button = _big_button("HIT (draw)", Color("#5bb87a"))
	stay_button = _big_button("STAY (bank)", Color("#5b8dd9"))
	ready_button = _big_button("READY", Color("#d98e3d"))
	next_button = _big_button("NEXT ROUND", ACCENT)
	next_button.visible = false
	ready_button.visible = false
	hit_button.pressed.connect(_on_hit)
	stay_button.pressed.connect(_on_stay)
	ready_button.pressed.connect(_on_ready)
	next_button.pressed.connect(_on_next_round)
	buttons.add_child(hit_button)
	buttons.add_child(stay_button)
	buttons.add_child(ready_button)
	buttons.add_child(next_button)


func _big_button(text: String, color: Color) -> Button:
	var b := Button.new()
	b.text = text
	# Out of the focus chain on purpose, and the reason is the one asymmetry of this
	# game: a draw cannot be taken back. On the desktop a click leaves the button it
	# hit focused, and a focused button answers Space and Enter with its own `pressed`
	# (`_key_is_taken()` hands it the key) — so the player who clicked HIT and then
	# pressed Enter, meaning "bank", would instead draw a second card. The table's
	# whole keyboard interface is the two keys of `§12.2`, which the layer answers for
	# the seat whose turn it is, so these four never need to hold it themselves.
	# Everything else stays focusable and keeps its own answer to the press: the
	# menu's buttons, the seed and players fields, and an action-target button, which
	# names an opponent rather than taking a card back.
	b.focus_mode = Control.FOCUS_NONE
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


## Build the sound helper and the one `AudioStreamPlayer` it plays through. The
## player is parented under `bg` (the full-screen color rect), NOT under the UI
## root: `tests/test_ui_picking.gd` pins the root's child set to exactly bg, menu,
## table layer and bot timer, and an `AudioStreamPlayer` only plays once it is
## inside the tree — which `bg` already is by the time `_ready` reaches here.
func _build_sound(host: Node) -> UiSound:
	sound_player = AudioStreamPlayer.new()
	host.add_child(sound_player)
	var s := UiSound.new()
	s.set_player(sound_player)
	return s


# ---------------------------------------------------------------- card views

func make_card_view(c: Card, small := false) -> PanelContainer:
	var panel := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = (CARD_COLORS_CB if colorblind else CARD_COLORS).get(c.kind, PANEL)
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
	l.add_theme_color_override("font_color", _card_ink(c.kind))
	panel.add_child(l)
	# The shape goes over the face it names, in that face's own ink, and only while the
	# safe palette is in use: a first run's card view is the two nodes it has always
	# been, the panel and its label.
	if colorblind and CARD_MARKS.has(c.kind):
		var mark := CardKindMark.new()
		mark.shape = CARD_MARKS[c.kind]
		mark.ink = _card_ink(c.kind)
		panel.add_child(mark)
	panel.custom_minimum_size = Vector2(52, 72) if not small else Vector2(34, 48)
	panel.tooltip_text = c.display_name()
	return panel


## The ink for a card face: dark on the light faces, white on the dark ones. Which
## faces are dark depends on which palette is in use, so both rules are stated rather
## than derived — and the shipped one is untouched by the switch. `#0072B2` is the one
## colour of the safe set that needs white text (5.2:1, against 3.2:1 for dark), and its
## sky-blue bonus face is the one that must not have it: 7.2:1 dark, 2.3:1 white.
func _card_ink(kind: int) -> Color:
	if kind == Card.Kind.MULTIPLIER or (kind == Card.Kind.BONUS and not colorblind):
		return Color("#ffffff")
	return Color("#1b1e2b")


# ---------------------------------------------------------------- refresh

func refresh() -> void:
	if state == null:
		return
	_sync_ready_gate()
	if _gate_on():
		# The one-line status gets the same treatment as the log: a human's action
		# flash from the seat that just ended ("You drew 7 — BUST!") must not linger
		# into the next player's gated frame. There is no message that belongs on a
		# hand-off — the pass banner in the centre is the whole screen — so it is
		# cleared rather than redacted, which also covers the bot-flash wording.
		message_label.text = ""
	round_label.text = "Round %d" % state.round_number
	deck_label.text = "Deck: %d" % state.deck.size()
	_sync_log()
	_rebuild_opponents()
	_refresh_center()
	_rebuild_my_row()
	var gating := _gate_on()
	pass_label.visible = gating
	ready_button.visible = gating
	var human_turn := state.phase == GameState.Phase.TURN and not _is_bot(state.current)
	hit_button.disabled = not human_turn or gating
	stay_button.disabled = not human_turn or gating
	next_button.visible = state.phase == GameState.Phase.ROUND_END
	if state.phase == GameState.Phase.GAME_OVER:
		message_label.text = "*** %s WINS with %d! ***" % [
			state.players[state.winner].name, state.players[state.winner].total_score]
		# `refresh()` runs on every state change, so latch the fanfare to once a game;
		# `_on_start` clears the latch for the next one.
		if not win_sound_played:
			win_sound_played = true
			_cue(UiSound.WIN)


func _rebuild_opponents() -> void:
	for child in opponents_box.get_children():
		child.queue_free()
	for i in range(state.players.size()):
		if i == state.current and i == _hand_seat() and _on_the_clock():
			# Whoever the hand area shows is not repeated in this row — and the hand
			# area keeps showing them while a drawn Anchor/Squall waits for its
			# target, so `ACTION_PENDING` counts as "on the clock" here too. Leaving
			# it out listed the acting human's hand twice at the same time: once in
			# the row, once under the "Play X on:" prompt.
			continue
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
	# seat has a different name — otherwise the panel read "You  (you)". In hotseat
	# every seat is a local player, so it would single out nobody.
	var marker := "  (you)" if i == 0 and p.name != "You" and not _hotseat() else ""
	name_l.text = p.name + marker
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
	if _hide_hand(i):
		var hidden := Label.new()
		hidden.text = "hidden (%d)" % p.round_cards.size()
		hidden.add_theme_font_size_override("font_size", 12)
		hidden.modulate = DIM
		cards.add_child(hidden)
	else:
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
	if _gate_on():
		# Nothing that belongs to the next player is on screen before READY:
		# their projected score and bust risk are read off their own hidden row.
		pass_label.text = "Pass to %s — press READY to continue" % p.name
		info_scores.text = ""
		risk_label.text = ""
		return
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
	var idx := _hand_seat()
	if idx < 0:
		if _gate_on():
			var note := Label.new()
			note.text = "[ hand hidden — %s has not pressed READY ]" % state.players[state.current].name
			note.add_theme_font_size_override("font_size", 14)
			note.modulate = DIM
			my_box.add_child(note)
		my_score_label.text = ""
		return
	var p := state.players[idx]
	for c in p.round_cards:
		my_box.add_child(make_card_view(c))
	my_score_label.text = "   %s — round %d / total %d" % [p.name, state.projected_score(idx), p.total_score]


func _hand_seat() -> int:
	## Whose cards the hand area shows. Single human: whoever is acting, exactly
	## as the table always did. Hotseat: only the human holding the device, and
	## only after READY, so nothing of the last player lingers.
	if not _hotseat():
		return state.current if state.phase != GameState.Phase.ROUND_END else _last_scorer()
	if awaiting_ready:
		return -1
	return shown_seat


func _hide_hand(i: int) -> bool:
	## Hotseat privacy for the seat panels: a human sees cards only in the hand
	## area, so every human seat is drawn face down in this row. Bot hands stay as
	## open as they always were in this UI.
	if not _hotseat():
		return false
	return not _is_bot(i)


func _last_scorer() -> int:
	var best := 0
	var best_score := -1
	for i in range(state.players.size()):
		if not state.players[i].busted and state.players[i].round_score() > best_score:
			best_score = state.players[i].round_score()
			best = i
	return best


func _sync_log() -> void:
	# Trim/reset only when the engine's ring buffer wrapped under us (see _add_log):
	# a new game clears it in _on_start, so last_log_index==0 already there.
	if last_log_index > state.log.size():
		last_log_index = 0
		for child in log_box.get_children():
			child.queue_free()
	while last_log_index < state.log.size():
		var l := Label.new()
		l.set_meta("raw", state.log[last_log_index])  # the engine's own line, untouched
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		l.add_theme_font_size_override("font_size", 12)
		log_box.add_child(l)
		last_log_index += 1
	# Redaction is a per-rendered-frame concern, not a bake-on-append one: every
	# line on the panel is re-derived from the engine's original text against the
	# CURRENT gate state. A line that was public when written (a bot's play, or a
	# revealed seat's own draw) becomes private the moment the next seat's gated
	# frame comes up, and public again once that seat is on the clock. state.log
	# itself is never mutated — the CLI transcript and the byte-identity gate are
	# untouched, because they read the engine, not this panel.
	for child in log_box.get_children():
		if child.is_queued_for_deletion():
			continue  # the previous game's labels leave the tree at the end of frame
		var raw: String = child.get_meta("raw")
		child.text = _redact_log_line(raw)
		child.modulate = TEXT if not raw.begins_with("---") else ACCENT
	log_scroll.scroll_horizontal = 0


# ---------------------------------------------------------------- log redaction
#
# Pass-and-play privacy on a gated frame. These helpers turn one engine log line
# into the version that is safe to *paint* while the device is changing hands: a
# hidden seat's card faces become "a card", and the numbers that name its hidden
# hand (the round score it banked, stayed on, or lost, and the round score an
# Anchor forced out of a hidden rival) are degraded to words. The scoreboard stays
# honest: running totals, the fixed Overdraw bonus, the winner's final and the
# public "Squall"/"Anchor"/"Parachute" action words are never touched. Nothing
# here mutates `state.log` — every line is re-derived from the engine text each
# frame (see _sync_log), so the headless CLI transcript is byte-for-byte unchanged.

## The redacted form of one engine log line for the frame being rendered now.
func _redact_log_line(line: String) -> String:
	# Only the gated frame needs redaction. When the gate is down the on-screen
	# human is the seat on the clock (or it is a bot's turn or a round end), and
	# every line the panel can then hold is one the game makes public anyway.
	if not _gate_on():
		return line
	# "X anchors Y — forced to bank N": the number is the TARGET's hand, not the
	# actor's, so it is judged on Y. The anchor line names no drawn card face of
	# its own, so nothing else about it is private.
	if line.contains(" anchors ") and line.contains(" — forced to bank "):
		var tail := line.get_slice(" — forced to bank ", 1)  # "N" (the target's round score)
		var target := line.get_slice(" — forced to bank ", 0).get_slice(" anchors ", 1)
		if _name_is_hidden_human(target):
			return line.replace(" — forced to bank " + tail, " — forced to bank their round")
		return line
	var actor := _line_actor(line)
	if actor < 0:
		return line  # a round header, "New game", or a win line: no seat is spoken of
	if _is_bot(actor):
		return line  # bot hands are open book in this UI, gate or no gate
	# A hidden human seat: its drawn card faces and its own composition numbers go.
	line = _hold_parachute(line)
	line = _hide_card_after(line, " draws ")
	line = _hide_card_after(line, " is forced to draw ")
	line = _hide_card_after(line, " discards opening ")
	line = _hide_card_after(line, " BUSTS on ", "!")
	line = _hide_card_after(line, " on a duplicate ", "", "card")
	line = _hide_card_after(line, "flips ")
	line = _hide_card_after(line, " drops the ", "", "action")
	return _hide_round_score(line)


## Which seat (if any) a line is spoken about: the engine always writes its lines
## as "<name> <verb>", so the actor is the leading player name. `*** … WINS ***`,
## `--- Round …` and `New game:` match none and return -1.
func _line_actor(line: String) -> int:
	for i in range(state.players.size()):
		var nm: String = state.players[i].name
		if line == nm or line.begins_with(nm + " ") or line.begins_with(nm + "'"):
			return i
	return -1


## Is this bare seat name a human whose hand is private on the current frame?
## While the gate is up no human seat is revealed, so any human name is hidden and
## any bot name is not; a name that is not a seat's (never expected) is not hidden.
func _name_is_hidden_human(nm: String) -> bool:
	for i in range(state.players.size()):
		if state.players[i].name == nm:
			return not _is_bot(i)
	return false


## Replace the one whitespace-delimited card token that follows `marker` with
## `a card`, keeping any `trailing` punctuation the engine glued to it and every
## other token in the line untouched — so a card whose face is digits never
## corrupts an unrelated number sharing the line.
func _hide_card_after(line: String, marker: String, trailing := "", repl := "a card") -> String:
	var i := line.find(marker)
	if i < 0:
		return line
	var start := i + marker.length()
	var word := line.substr(start).get_slice(" ", 0)
	if word == "":
		return line
	if trailing != "" and word.ends_with(trailing):
		return line.replace(marker + word, marker + repl + trailing)
	return line.replace(marker + word, marker + repl)


## "X hits OVERDRAW!" is public (the rivals row carries the +OVERDRAW marker) but
## "X holds a Parachute" names a specific card still in a hidden hand.
func _hold_parachute(line: String) -> String:
	return line.replace(" holds a Parachute", " holds a bonus card")


## Degrade the hidden seat's composition numbers to words: the round score it
## stayed on, lost, or banked. The running total in "banks N (total M)" is public
## and stays; only N (which is `round_score()`, a sum over the hidden row) goes.
func _hide_round_score(line: String) -> String:
	var i := line.find(" stays with ")
	if i >= 0:
		return line.substr(0, i) + " stays"
	i = line.find(" loses the round (")
	if i >= 0:
		return line.substr(0, i) + " loses the round"
	i = line.find(" banks ")
	if i >= 0:
		var j := line.find(" (total ")
		return line.substr(0, i) + " banks their round" + (line.substr(j) if j > i else "")
	return line


# ---------------------------------------------------------------- input

## Fire a generated tone through the sound helper. `UiSound.play()` itself ignores
## the cue when muted, when no player is wired or when the name is unknown, so this
## is safe to call from any transition point without a guard.
func _cue(tone: String) -> void:
	if sound != null:
		sound.play(tone)


## Map one `GameState.hit()` result to a tone: a duplicate buzzes, an Overdraw
## fanfares, any other card is the draw tick. An exhausted deck drew nothing, so
## it stays silent. Shared by the human's HIT and the bot's draw.
func _cue_hit(r: Dictionary) -> void:
	if r["card"] == null:
		return
	if r["busted"]:
		_cue(UiSound.BUST)
	elif r["overdraw"]:
		_cue(UiSound.WIN)
	else:
		_cue(UiSound.DRAW)


func _on_hit() -> void:
	# Defensive gate: a scripted press of this handler would otherwise act for the
	# next player while the pass-device gate is up. The buttons are already disabled
	# (`refresh()`), but the handler is also reachable by name (the smoke driver and
	# `capture_shots.gd`), so the gate is tested here too.
	if _gate_on():
		return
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
	_cue_hit(r)
	refresh()
	_maybe_schedule_bot()


func _on_stay() -> void:
	if _gate_on():
		return
	if state.phase != GameState.Phase.TURN:
		return
	var p := state.players[state.current]
	state.stay()
	message_label.text = "%s banks %d." % [p.name, p.round_score()]
	_cue(UiSound.BANK)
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


# ---------------------------------------------------------------- hotseat gate

func _hotseat() -> bool:
	return humans >= 2


func _gate_on() -> bool:
	## True while a human seat waits for its player to take the device.
	return _hotseat() and awaiting_ready


func _sync_ready_gate() -> void:
	## Pass-and-play privacy is one rule: the seat on screen changes hands only
	## through the READY gate. Bots, round ends and game overs need no press, so
	## they disarm it and leave the hand area empty on their own.
	if not _hotseat():
		return
	var human := _on_the_clock() and not _is_bot(state.current)
	var target := state.current if human else -1
	if target == shown_seat:
		return
	shown_seat = target
	awaiting_ready = target >= 0


func _on_the_clock() -> bool:
	## True while some seat is acting: a plain turn, or a drawn Anchor/Squall
	## waiting for its target (which keeps the clock on the same seat).
	return state.phase == GameState.Phase.TURN or state.phase == GameState.Phase.ACTION_PENDING


func _on_ready() -> void:
	if not _gate_on():
		return
	awaiting_ready = false
	refresh()


# ---------------------------------------------------------------- bots

func _is_bot(i: int) -> bool:
	return bot_named(state.players[i].name)


## The seat-naming contract the whole UI hangs on: a seat is bot-driven exactly
## when its name carries the "Bot" prefix (see AGENTS.md, Key Facts). Static and
## pure so tests/test_hotseat_ui.gd can pin it against `seat_names`.
static func bot_named(name: String) -> bool:
	return name.begins_with("Bot")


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
				_cue_hit(r)
			else:
				var p := state.players[state.current]
				state.stay()
				message_label.text = "%s stays with %d." % [p.name, p.round_score()]
				_cue(UiSound.BANK)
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


# ---------------------------------------------------------------- menu settings
#
# What the menu was set to is what the next run opens with: seats, humans, seed, the
# Sound switch and the Colorblind switch, in one ConfigFile under `user://`
# (docs/RULES.md §12.1).
# The five menu controls are the whole of it — a game in progress is never stored
# here, and the engine still has exactly one home in `GameState`.

const SETTINGS_PATH := "user://overdraw.cfg"
const SETTINGS_SECTION := "menu"

## The file this UI reads at `_ready` and writes at START. `scripts/tools/ui_smoke.gd`
## and `tests/test_ui_settings.gd` point it at a scratch path before adding the
## scene to the tree, so the gate neither reads nor overwrites what the player left
## behind — which is what lets the smoke assert the *first-run* defaults at all.
var settings_path := SETTINGS_PATH


## Apply the remembered settings to the menu's own controls. Absence and unusability
## are not errors, and they are not all the same thing either: no file at all leaves
## every control on the value it was built with, while a key that is missing, wrongly
## typed or out of range leaves that one control alone — the first clamps to what the
## control allows, the second is no value at all.
func _load_menu_settings() -> void:
	var text := _settings_text()
	if text == "":
		return  # nothing readable: the shipped defaults stand
	var cfg := ConfigFile.new()
	if cfg.parse(text) != OK:
		return
	# A SpinBox clamps its own value, so a hand-edited `players=99` comes back as
	# the 8 the seat limit allows. The humans count has no such range: it is turned
	# into an option index and clamped by hand, because `OptionButton.select()` out
	# of range is an engine error rather than a no-op. Clamped *before* the index is
	# computed: `humans - 1` on a hand-edited INT64_MIN wraps to the maximum, which
	# would then clamp to the far end of the list and open on four humans.
	players_spin.value = _remembered_int(cfg, "players", int(players_spin.value))
	seed_spin.value = _remembered_int(cfg, "seed", int(seed_spin.value))
	var humans := _remembered_int(cfg, "humans", humans_option.selected + 1)
	humans_option.select(clampi(humans, 1, humans_option.item_count) - 1)
	var on := _remembered_bool(cfg, "sound", sound_toggle.button_pressed)
	if on != sound_toggle.button_pressed:
		# Setting the switch is what calls `_on_sound_toggled`, the same route a
		# press takes, so the helper never disagrees with the control beside it.
		sound_toggle.button_pressed = on
	var safe := _remembered_bool(cfg, "colorblind", colorblind_toggle.button_pressed)
	if safe != colorblind_toggle.button_pressed:
		# Same route, same reason: `_on_colorblind_toggled` is what the press handler
		# is, so the palette the table draws cannot disagree with the switch.
		colorblind_toggle.button_pressed = safe


## Write the five menu values. START is the one moment the UI knows the player
## meant what the controls showed; a file this run cannot write is not a reason to
## stop the game, so `save()`'s error code is deliberately not acted on.
func _save_menu_settings() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value(SETTINGS_SECTION, "players", int(players_spin.value))
	cfg.set_value(SETTINGS_SECTION, "humans", humans_option.selected + 1)
	cfg.set_value(SETTINGS_SECTION, "seed", int(seed_spin.value))
	cfg.set_value(SETTINGS_SECTION, "sound", sound_toggle.button_pressed)
	cfg.set_value(SETTINGS_SECTION, "colorblind", colorblind_toggle.button_pressed)
	cfg.save(settings_path)


## The text of `settings_path`, or "" when there is no readable file, or its contents
## are not shaped like something `_save_menu_settings` could have written.
##
## The shape check is what keeps a corrupt file quiet, and it is load-bearing rather
## than paranoid: `ConfigFile.load` prints its own `ERROR: ConfigFile parse error ...`
## to stderr (measured on 4.8), and `tools/check.sh` fails its GUI stages on any ERROR
## line. So a file the player cannot have meant — one opened in an editor and typed
## into, or truncated mid-write — would otherwise fail a build instead of falling back
## to the defaults. A value here is only allowed to be what `save()` of these five keys
## can produce, or what a hand edit of them can parse: a comment line, a blank, a
## `[section]` header, or `key=` followed by an int, a float, `true`/`false`, or one
## quoted string that actually ends. Anything else is read as no file at all. A quoted
## value passes: it parses cleanly, and `_remembered_int` and `_remembered_bool` are what
## turn it back into "no value".
func _settings_text() -> String:
	if not FileAccess.file_exists(settings_path):
		return ""
	var f := FileAccess.open(settings_path, FileAccess.READ)
	if f == null:
		return ""
	var text := f.get_as_text()
	f.close()
	for raw in text.split("\n"):
		var line := raw.strip_edges()
		if line == "" or line.begins_with(";"):
			continue
		if line.begins_with("["):
			# A section header: non-empty, closed, and not itself carrying a quote.
			if not line.ends_with("]") or line.length() < 3 or line.contains("\""):
				return ""
			continue
		var eq := line.find("=")
		if eq < 1:
			return ""  # neither a header nor a key
		var v := line.substr(eq + 1).strip_edges()
		if v.is_valid_int() or v.is_valid_float() or v == "true" or v == "false":
			continue
		if v.length() > 1 and v.begins_with("\"") and v.ends_with("\"") \
				and not v.substr(1, v.length() - 2).contains("\"") \
				and not _quote_is_escaped(v):
			continue  # one quoted string, quotes and all
		return ""
	return text


## Whether the closing quote of a quoted value is really an escaped one: `seed="abc\"`.
## Such a line is a string that never ends, and the engine's parser says so out loud
## (`ERROR: ConfigFile parse error ...: Expected value, got 'ERROR'`, measured on 4.8)
## before returning, so the guard has to refuse it rather than hand it to `parse`.
## Counting the backslashes in front of the quote is what makes it exact: an even run
## means they escaped each other, so `"a\\"` is a finished string and stays readable.
func _quote_is_escaped(value: String) -> bool:
	var body := value.substr(0, value.length() - 1)  # drop the closing quote
	var run := 0
	while run < body.length() and body[body.length() - 1 - run] == "\\":
		run += 1
	return run % 2 == 1


## The remembered int for `key`, or `fallback`. The type test is not fussiness: a
## hand-edited `players="abc"` reads back as a String, and assigning that to a
## SpinBox value is a runtime error. A float needs a second test: `int()` of anything
## outside the 64-bit range wraps to INT64_MIN (measured on 4.8, so `players=1e30`
## would reach the SpinBox as the smallest possible int and come back as its *minimum*,
## two seats, when the file asked for the most), and `nan` and `inf` wrap the same way
## while not being numbers at all. So a float is clamped into the int range first, and a
## non-finite one is no value.
func _remembered_int(cfg: ConfigFile, key: String, fallback: int) -> int:
	var v: Variant = cfg.get_value(SETTINGS_SECTION, key, fallback)
	if v is int:
		return int(v)
	if v is float:
		var f := float(v)
		if not is_finite(f):
			return fallback
		return int(clampf(f, -9.0e18, 9.0e18))
	return fallback


## The remembered bool for `key`, or `fallback` for any other type.
func _remembered_bool(cfg: ConfigFile, key: String, fallback: bool) -> bool:
	var v: Variant = cfg.get_value(SETTINGS_SECTION, key, fallback)
	return bool(v) if v is bool else fallback


# ---------------------------------------------------------------- keyboard
#
# Space draws, Enter banks: the two keys a player actually wants on a table that
# already says "HIT (draw)" and "STAY (bank)". Every route below goes through the
# same handler the on-screen button is wired to, so the guards those handlers carry
# — the pass-device gate first, then the phase — are in force for a key press
# exactly as they are for a click. There is no second path into the engine, which
# is the point: `docs/RULES.md` §9's rule that a gated frame cannot act for the
# next player holds for the keyboard because the keyboard asks the same question.
#
# `_unhandled_input`, not `_gui_input`, and that is measured rather than stylistic
# (Godot 4.8, headless):
#   * `_gui_input` is only called for the control that owns the event, and this
#     root Control is not in the focus chain at all (`focus_mode` NONE), so a key
#     press would never reach it here;
#   * a focused text field takes Enter always, and Space whenever the event carries
#     the text an OS sends — which is what makes typing a seed (a `SpinBox` wraps a
#     `LineEdit`) safe before this layer says anything;
#   * a focused, enabled `Button` is the one control that fires its own `pressed`
#     on Space/Enter *and* leaves the key unhandled, so `_key_is_taken` answers for
#     it. Without that, the press a player aims at the menu's focused "How to play"
#     would both open the rules and start the game. The table's own four buttons are
#     kept out of the focus chain for the same reason (`_big_button`).

## The two table keys, plus Enter on the menu's START. Echoes (a held key) are
## dropped: they would repeat a draw one frame after the press the player meant.
func _unhandled_input(event: InputEvent) -> void:
	var k := event as InputEventKey
	if k == null or not k.pressed or k.echo or _key_is_taken():
		return
	if not table_root.visible:
		# The menu screen: only Enter, only while the start body is what the menu is
		# showing (the rules card replaces it), and only while no game is running —
		# the UI has no way back to the menu, so this cannot restart one.
		if state == null and not rules_panel.visible \
				and (k.keycode == KEY_ENTER or k.keycode == KEY_KP_ENTER):
			accept_event()
			_on_start()
		return
	match k.keycode:
		KEY_SPACE:
			if not hit_button.disabled:
				accept_event()
				_on_hit()
		KEY_ENTER, KEY_KP_ENTER:
			_accept_key()


## Enter is "the one thing this screen is asking for", in the order the table asks
## for it: take the device, then play on, then bank. Space is never on this list:
## a wrong draw cannot be undone, so the destructive key needs its own binding.
func _accept_key() -> void:
	if _gate_on() and ready_button.visible:
		accept_event()
		_on_ready()
	elif next_button.visible:
		# `refresh()` shows this button at `ROUND_END` and only there, and it
		# disables HIT and STAY with the same phase test, so being reached at all
		# means next round is the only action on offer.
		accept_event()
		_on_next_round()
	elif not stay_button.disabled:
		accept_event()
		_on_stay()


## True when the focused control owns this key press and has to answer it itself.
func _key_is_taken() -> bool:
	var focus := get_viewport().gui_get_focus_owner()
	if focus == null or not focus.is_visible_in_tree():
		return false
	if focus is BaseButton:
		# A live button acts on Space/Enter on its own, so its press is its own. A
		# disabled one does neither, so its key comes back here. The table's four
		# action buttons are never in this branch: `_big_button` keeps them out of
		# the focus chain, which is what makes Enter mean the same thing on every
		# frame of a turn.
		return not (focus as BaseButton).disabled
	# The text fields. The engine already keeps their Enter, and a real
	# text-carrying Space, out of unhandled input; stating the rule here is what
	# keeps a key event that arrives without text from firing a game action into a
	# field the player is still typing a seed into.
	return focus is LineEdit or focus is TextEdit
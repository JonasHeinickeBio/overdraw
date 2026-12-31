extends GutTest
## The opt-in colourblind-safe card palette (`scripts/ui/main.gd`, `CARD_COLORS_CB`,
## `CARD_MARKS`) and the marker it draws (`scripts/ui/card_kind_mark.gd`).
##
## A palette that merely looks different is not a feature, so these tests measure the
## two claims on the switch:
##
##   1. the six faces stay apart **when red and green are gone**. Each face is pushed
##      through the Vienot, Brettel & Mollon 1999 dichromacy transforms — the same
##      simulation the published Okabe-Ito set was chosen against — and the closest
##      pair is measured in CIE76 `delta-E`. The safe set has to clear a floor; the
##      shipping set, which contains the defect the switch exists to fix, must not.
##      That second assertion is what gives the first one teeth: a transform that
##      computed nothing would leave both palettes looking equally separated.
##   2. colour is never the whole cue. Every kind but `NUMBER` gains a `CardKindMark`,
##      five kinds get five different shapes, and a face keeps enough contrast with the
##      ink drawn on it to be read.
##
## Plus the promise the rest of the UI rests on: with the switch off, a card face is
## the panel and the label it has always been, in the colours it has always had.
##
## Like `test_ui_settings.gd`, this hosts the real scene with `settings_path` pointed at
## a scratch file before `add_child()`, so it reads neither its own nor the player's
## remembered settings.

const UI := preload("res://scripts/ui/main.gd")
const SCRATCH_NAME := "test_ui_colorblind.cfg"
const SCRATCH_SETTINGS := "user://" + SCRATCH_NAME

## The floor the safe palette has to clear, in CIE76 `delta-E`, under both of the red
## green deficiencies. Measured: 24.8 protanopia, 24.9 deuteranopia, for the closest
## pair (the sky-blue bonus against the blue multiplier). Twenty is comfortably below
## what ships and comfortably above what a mis-picked hex would produce, so the number
## constrains a future edit without freezing this one.
const SEPARATION_FLOOR := 20.0

## The Vienot/Brettel/Mollon 1999 protanopia and deuteranopia transforms, applied to
## linear sRGB. Rows of a 3x3 matrix.
const PROTAN := [Vector3(0.152286, 1.052583, -0.204868),
	Vector3(0.114503, 0.786281, 0.099216),
	Vector3(-0.003882, -0.048116, 1.051998)]
const DEUTAN := [Vector3(0.367322, 0.860646, -0.227968),
	Vector3(0.280085, 0.672501, 0.047413),
	Vector3(-0.011820, 0.042939, 0.968881)]

var _ui
var _old_size := Vector2.ZERO


func before_each() -> void:
	_old_size = get_tree().root.size
	get_tree().root.size = Vector2(1280, 720)
	_remove_scratch()
	_ui = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	_ui.settings_path = SCRATCH_SETTINGS
	get_tree().root.add_child(_ui)


func after_each() -> void:
	if is_instance_valid(_ui.bots_check):
		_ui.bots_check.free()
	_ui.free()
	get_tree().root.size = _old_size
	_remove_scratch()


# ---------------------------------------------------------------- the two palettes

func test_the_safe_palette_names_every_kind() -> void:
	## A kind missing from the safe dict would fall through to `PANEL` in
	## `make_card_view` and turn into a grey card in the middle of a set chosen to be
	## readable — the same failure the shipped dict cannot have, because nothing reads it.
	for kind in UI.CARD_COLORS:
		assert_true(UI.CARD_COLORS_CB.has(kind),
			"kind %s is in the safe palette too" % str(kind))
	for kind in UI.CARD_COLORS_CB:
		assert_true(UI.CARD_COLORS.has(kind),
			"and the safe palette invents no kind of its own (got %s)" % str(kind))


func test_the_safe_palette_changes_every_kind_but_the_paper() -> void:
	## `NUMBER` keeps its face on purpose (a card whose digits name it needs no colour),
	## and the five kinds whose face *is* their name must change or the switch has bought
	## nothing for a deuteranope.
	for kind in UI.CARD_COLORS:
		var shipped: Color = UI.CARD_COLORS[kind]
		var safe: Color = UI.CARD_COLORS_CB[kind]
		if kind == Card.Kind.NUMBER:
			assert_eq(safe.to_html(), shipped.to_html(),
				"a number card keeps the paper face it has always had")
		else:
			assert_ne(safe.to_html(), shipped.to_html(),
				"kind %s gets its own safe colour" % str(kind))


func test_the_safe_palette_wears_six_different_faces() -> void:
	## Two kinds in one colour would be worse than the defect being fixed: the safe set
	## has to be an injection, not just a shuffle.
	var seen := {}
	for kind in UI.CARD_COLORS_CB:
		var html: String = UI.CARD_COLORS_CB[kind].to_html()
		assert_false(seen.has(html),
			"%s is worn by %s already" % [html, str(seen.get(html, ""))])
		seen[html] = kind
	assert_eq(seen.size(), UI.CARD_COLORS_CB.size(), "one colour per kind")


func test_the_safe_palette_stays_apart_without_red_green() -> void:
	## The claim on the switch. Measured on the two palettes, worst pair over the fifteen
	## combinations of the six faces:
	##
	##   protanopia  safe 24.8   shipped 12.0
	##   deuteranopia safe 24.9   shipped  2.2   (the bonus against the multiplier)
	##
	## A `delta-E` under about 10 is "the same colour, roughly"; the shipped pair is under
	## 3. The floor and the comparison are both asserted, so a hex edited into a
	## lookalike of another kind fails here.
	for m in [PROTAN, DEUTAN]:
		var safe := _worst_separation(UI.CARD_COLORS_CB, m)
		assert_gt(safe[0], SEPARATION_FLOOR,
			"the safe palette's closest pair is %s against %s at delta-E %.1f"
			% [str(safe[1]), str(safe[2]), safe[0]])
		var shipped := _worst_separation(UI.CARD_COLORS, m)
		assert_lt(shipped[0], SEPARATION_FLOOR,
			"and the shipped palette is measured broken on the same scale (%.1f), which is "
			% shipped[0] + "what makes the test above mean something")


func test_every_safe_face_keeps_its_text_legible() -> void:
	## The other half of "safe": a face that separates from its neighbours but swallows
	## its own number is not readable. 3:1 is the WCAG large-text floor, and the card
	## numbers are drawn at 20 px and 13 px. Which ink each face gets is
	## `_card_ink()`'s answer, so the test asks the UI rather than assuming dark.
	_ui._on_colorblind_toggled(true)
	for kind in UI.CARD_COLORS_CB:
		var face: Color = UI.CARD_COLORS_CB[kind]
		var ink: Color = _ui._card_ink(kind)
		var ratio := _contrast(face, ink)
		assert_gt(ratio, 3.0,
			"%s: ink %s on face %s is %.2f:1" % [str(kind), ink.to_html(),
				face.to_html(), ratio])


# ---------------------------------------------------------------- the markers

func test_every_kind_but_the_numbers_owns_a_shape() -> void:
	## The dict is the contract `make_card_view` reads, so it is asserted directly: five
	## kinds, five shapes, no repeats, and `NUMBER` absent because a plain face is its
	## marker. The five `CardKindMark.Shape` values are all used, so the palette has no
	## spare shape and no kind has no shape.
	var shapes := {}
	for kind in UI.CARD_MARKS:
		assert_ne(kind, Card.Kind.NUMBER, "a number card is not marked: its digits are")
		shapes[kind] = UI.CARD_MARKS[kind]
	assert_eq(shapes.size(), 5, "one marker for each of the five special kinds")
	var used := {}
	for kind in UI.CARD_MARKS:
		used[UI.CARD_MARKS[kind]] = true
	assert_eq(used.size(), 5, "and no two kinds share a shape (got %s)" % str(used))


func test_the_shipped_face_is_still_just_its_panel_and_label() -> void:
	## The switch is off, so a card view must be exactly the two nodes it has always
	## been, in the colour it has always had. This is the pixel promise: a marker on a
	## default card, or a recoloured default card, changes what every screenshot shows.
	assert_false(_ui.colorblind, "a first run has the switch off")
	for c in _one_of_each_kind():
		var view: PanelContainer = _ui.make_card_view(c)
		var face: Color = (view.get_theme_stylebox("panel") as StyleBoxFlat).bg_color
		assert_eq(face.to_html(), UI.CARD_COLORS[c.kind].to_html(),
			"a %s face is still the shipped colour" % c.display_name())
		assert_eq(view.get_child_count(), 1,
			"and its only child is still the label that names it")
		assert_eq(_ui._card_ink(c.kind).to_html(),
			(view.get_child(0) as Label).get_theme_color("font_color").to_html(),
			"the label is drawn in the ink the UI says it is")
		view.free()


func test_the_switch_puts_a_marker_on_every_marked_kind() -> void:
	_ui._on_colorblind_toggled(true)
	for c in _one_of_each_kind():
		var view: PanelContainer = _ui.make_card_view(c)
		var face: Color = (view.get_theme_stylebox("panel") as StyleBoxFlat).bg_color
		assert_eq(face.to_html(), UI.CARD_COLORS_CB[c.kind].to_html(),
			"with the switch on, a %s face wears the safe colour" % c.display_name())
		var marks := _marks(view)
		if c.kind == Card.Kind.NUMBER:
			assert_eq(marks.size(), 0, "and a number card is still plain")
		else:
			assert_eq(marks.size(), 1, "a %s face gains one marker" % c.display_name())
			assert_eq(marks[0].shape, UI.CARD_MARKS[c.kind],
				"of the shape the dict names for its kind")
			assert_eq(marks[0].ink.to_html(), _ui._card_ink(c.kind).to_html(),
				"in the same ink as the text it sits beside, so it reads on that face")
			assert_eq(marks[0].mouse_filter, Control.MOUSE_FILTER_IGNORE,
				"and out of the way of the mouse, so the card's own tooltip still works")
		view.free()


func test_the_switch_moves_the_table_already_on_screen() -> void:
	## A palette applied only to the next game would leave a player staring at the
	## colours they just asked to leave behind, so `_on_colorblind_toggled` redraws. The
	## card is dealt through the engine (`deck._cards`, the supported way) rather than
	## appended to a row: this asserts what the table renders.
	_ui.seed_spin.value = 42
	_ui.bots_check.set_pressed_no_signal(true)
	_ui._on_start()
	_ui.state.deck._cards.clear()
	_ui.state.deck._cards.append(Card.bonus(6))
	_ui._on_hit()
	var wanted := Card.bonus(6).display_name()
	var before: PanelContainer = _face_named(_ui, wanted)
	assert_not_null(before, "the table is drawing the %s it was dealt" % wanted)
	assert_eq(_marks(before).size(), 0, "with the switch off, marker-free")
	_ui._on_colorblind_toggled(true)
	var during: PanelContainer = _face_named(_ui, wanted)
	assert_not_null(during, "the redraw kept the card on the table")
	assert_eq(_marks(during).size(), 1, "and put a marker on it")
	assert_eq(_face_of(during).to_html(), UI.CARD_COLORS_CB[Card.Kind.BONUS].to_html(),
		"in the safe palette, on a face that existed before the switch moved")
	_ui._on_colorblind_toggled(false)
	var after: PanelContainer = _face_named(_ui, wanted)
	assert_eq(_marks(after).size(), 0, "turning it back takes the marker with it")
	assert_eq(_face_of(after).to_html(), UI.CARD_COLORS[Card.Kind.BONUS].to_html(),
		"and the colour the table was built in")


# ---------------------------------------------------------------- colour maths
#
# Kept here rather than in `scripts/ui` because nothing at runtime needs them: they are
# the measuring instrument for the claim on the palette, and the reason the claim can be
# re-measured when someone changes a hex.

func _one_of_each_kind() -> Array:
	return [Card.number(7), Card.bonus(2), Card.multiplier(), Card.anchor(),
		Card.squall(), Card.parachute()]


func _marks(view: PanelContainer) -> Array:
	var out: Array = []
	for child in view.get_children():
		if child is CardKindMark:
			out.append(child)
	return out


func _face_of(view: PanelContainer) -> Color:
	return (view.get_theme_stylebox("panel") as StyleBoxFlat).bg_color


func _face_named(node: Node, wanted: String) -> PanelContainer:
	for child in node.get_children():
		if child.is_queued_for_deletion():
			continue
		var panel := child as PanelContainer
		if panel != null and panel.tooltip_text == wanted:
			return panel
		var found := _face_named(child, wanted)
		if found != null:
			return found
	return null


func _worst_separation(palette: Dictionary, m: Array) -> Array:
	## The closest pair of faces in `palette` once `m` has been applied to both, as
	## [delta-E, kind A, kind B]. Fifteen pairs of six kinds, so the loop is the honest
	## way to say "nothing is closer than this".
	var kinds: Array = palette.keys()
	var worst := [1.0e9, null, null]
	for i in range(kinds.size()):
		for j in range(i + 1, kinds.size()):
			var d := _delta_e(_simulate(palette[kinds[i]], m),
				_simulate(palette[kinds[j]], m))
			if d < float(worst[0]):
				worst = [d, kinds[i], kinds[j]]
	return worst


func _simulate(color: Color, m: Array) -> Vector3:
	## One face through a dichromacy matrix: linear sRGB in, clipped linear sRGB out.
	var v := _to_linear(color)
	var r0: Vector3 = m[0]
	var r1: Vector3 = m[1]
	var r2: Vector3 = m[2]
	return Vector3(clampf(r0.dot(v), 0.0, 1.0), clampf(r1.dot(v), 0.0, 1.0),
		clampf(r2.dot(v), 0.0, 1.0))


func _to_linear(color: Color) -> Vector3:
	return Vector3(_lin(color.r), _lin(color.g), _lin(color.b))


func _lin(v: float) -> float:
	return v / 12.92 if v <= 0.04045 else pow((v + 0.055) / 1.055, 2.4)


func _delta_e(a: Vector3, b: Vector3) -> float:
	## CIE76 distance between two linear-sRGB colours, via CIE Lab (D65). The one number
	## a colour scientist and a CI log line can both agree on.
	var la := _lab(a)
	var lb := _lab(b)
	return sqrt(pow(la.x - lb.x, 2.0) + pow(la.y - lb.y, 2.0) + pow(la.z - lb.z, 2.0))


func _lab(v: Vector3) -> Vector3:
	var x := 0.4124 * v.x + 0.3576 * v.y + 0.1805 * v.z
	var y := 0.2126 * v.x + 0.7152 * v.y + 0.0722 * v.z
	var z := 0.0193 * v.x + 0.1192 * v.y + 0.9505 * v.z
	return Vector3(
		116.0 * _lab_f(y) - 16.0,
		500.0 * (_lab_f(x / 0.95047) - _lab_f(y)),
		200.0 * (_lab_f(y) - _lab_f(z / 1.08883)))


func _lab_f(t: float) -> float:
	return pow(t, 1.0 / 3.0) if t > 0.008856 else 7.787 * t + 16.0 / 116.0


func _contrast(face: Color, ink: Color) -> float:
	## The WCAG 2.x ratio between two colours: (L1 + 0.05) / (L2 + 0.05) over their
	## relative luminances, so 1.0 is invisible and 21.0 is black on white.
	var a := _luminance(_to_linear(face))
	var b := _luminance(_to_linear(ink))
	var hi := maxf(a, b)
	var lo := minf(a, b)
	return (hi + 0.05) / (lo + 0.05)


func _luminance(v: Vector3) -> float:
	return 0.2126 * v.x + 0.7152 * v.y + 0.0722 * v.z


func _remove_scratch() -> void:
	var dir := DirAccess.open("user://")
	if dir != null and dir.file_exists(SCRATCH_NAME):
		dir.remove(SCRATCH_NAME)

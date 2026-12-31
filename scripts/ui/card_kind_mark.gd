class_name CardKindMark
extends Control
## The shape that names a card's kind without using colour, drawn on a card face by
## `scripts/ui/main.gd` while the menu's Colorblind switch is on (`docs/RULES.md §13`).
##
## It is drawn, not typeset: Godot's built-in font carries no geometric characters —
## `Font.has_char` is false for ▲, ◆ and ● on 4.8 (measured) — so a text marker would
## render as a fallback box on a machine without a symbol font, which includes the
## Web build. `ColorRect` could not do it either: inside a `PanelContainer` every child
## gets the whole content rect, so a rectangle is the only shape available to one, and
## a rectangle that is the same for every kind names nothing.
##
## The five shapes are the ones that stay apart at nine pixels: a triangle, a diamond,
## a square, a disc and a cross. `NUMBER` carries none — its face is its digits, and a
## plain face is therefore the marker for "just a number".
##
## The node is a full-face overlay: the container sizes it to the panel's content rect
## and `_draw` hangs the shape off the top-right corner of that rect, which is why it
## follows a card that grows to fit a long name like "Parachute". It ignores the mouse
## so the card's own tooltip still works.

enum Shape { TRIANGLE, DIAMOND, SQUARE, DISC, CROSS }

const MARGIN := 4.0  ## how far the shape sits from the corner it is drawn in
const EXTENT := 9.0  ## the side of the box the shape is drawn inside

var shape: Shape = Shape.TRIANGLE
var ink := Color("#1b1e2b")


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var box := Rect2(size.x - MARGIN - EXTENT, MARGIN, EXTENT, EXTENT)
	var c := box.get_center()
	var r := EXTENT / 2.0
	match shape:
		Shape.TRIANGLE:
			_draw_poly(PackedVector2Array([
				Vector2(c.x, box.position.y), Vector2(box.end.x, box.end.y),
				Vector2(box.position.x, box.end.y)]))
		Shape.DIAMOND:
			_draw_poly(PackedVector2Array([
				Vector2(c.x, box.position.y), Vector2(box.end.x, c.y),
				Vector2(c.x, box.end.y), Vector2(box.position.x, c.y)]))
		Shape.SQUARE:
			draw_rect(box, ink)
		Shape.DISC:
			draw_circle(c, r, ink)
		Shape.CROSS:
			var arm := r * 0.42
			draw_rect(Rect2(c.x - arm, box.position.y, 2.0 * arm, EXTENT), ink)
			draw_rect(Rect2(box.position.x, c.y - arm, EXTENT, 2.0 * arm), ink)


func _draw_poly(points: PackedVector2Array) -> void:
	var colors := PackedColorArray()
	colors.resize(points.size())
	colors.fill(ink)
	draw_polygon(points, colors)

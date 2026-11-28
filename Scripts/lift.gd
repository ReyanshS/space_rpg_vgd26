# ---------------------------------------------------------------------------
# lift.gd: the lift at the end of a level, drawn in code (no picture file).
#
# level.gd makes one on top of the level's EXIT tiles (the exit is invisible
# otherwise) when the level has a `lift_text`. Walk into it and level.gd plays
# the lift ride (_lift_ride): he steps to the middle, the gates slide shut, the
# arrows blink, the floor shakes, the screen fades to black with the lift_text,
# and then the results screen comes up. NEXT LEVEL loads the next deck.
#
# Like push_crate.gd and power_cell.gd, it only draws and animates. The rules
# (when you've reached the exit) stay in level.gd.
# ---------------------------------------------------------------------------
class_name Lift
extends Node2D

const STEEL := Color(0.36, 0.4, 0.46)
const STEEL_DARK := Color(0.2, 0.23, 0.28)
const SHAFT := Color(0.04, 0.06, 0.08)
const HAZARD := Color(1.0, 0.78, 0.2)
const ARROW := Color(0.45, 1.0, 0.6)
const GATE := Color(0.62, 0.66, 0.72)

var size := Vector2(96, 64)        # the platform, in pixels (set by the level)
var entrance := Vector2i(0, -1)    # which side you walk in from (up = the top edge)

var _gate := 0.0                   # 0 = gates open, 1 = shut
var _blink := false                # the arrows flash while it rides
var _t := 0.0
var _arrows: Node2D                # the arrows glow in the dark (drawn on their own node)
var _lamp: PointLight2D


func _ready() -> void:
	_arrows = Node2D.new()
	_arrows.draw.connect(_draw_arrows)
	add_child(_arrows)
	LightFX.glow(_arrows)
	_lamp = LightFX.make(ARROW, size.length() * 0.9, 0.55)
	_lamp.position = size * 0.5
	add_child(_lamp)


func _process(delta: float) -> void:
	_t += delta
	if _blink:
		_arrows.queue_redraw()


## Slide the gates shut (await it). The level plays the sound.
func close() -> void:
	var tw := create_tween()
	tw.tween_method(_set_gate, 0.0, 1.0, 0.45).set_trans(Tween.TRANS_QUAD).set_ease(Tween.EASE_IN)
	await tw.finished


func _set_gate(v: float) -> void:
	_gate = v
	queue_redraw()


## The ride starts: the arrows flash and the light pulses.
func start_ride() -> void:
	_blink = true
	var tw := create_tween().set_loops(6)
	tw.tween_property(_lamp, "energy", 1.1, 0.12)
	tw.tween_property(_lamp, "energy", 0.4, 0.12)


func _draw() -> void:
	var r := Rect2(Vector2.ZERO, size)
	draw_rect(r, SHAFT)                                           # the dark shaft round it
	var plate := r.grow(-3)
	draw_rect(plate, STEEL)
	# floor plates: seams every 16 px, bolts at the corners of the platform
	var x := plate.position.x + 16.0
	while x < plate.end.x - 1.0:
		draw_rect(Rect2(x, plate.position.y, 1, plate.size.y), STEEL_DARK)
		x += 16.0
	var y := plate.position.y + 16.0
	while y < plate.end.y - 1.0:
		draw_rect(Rect2(plate.position.x, y, plate.size.x, 1), STEEL_DARK)
		y += 16.0
	for c in [plate.position, Vector2(plate.end.x - 2, plate.position.y),
			Vector2(plate.position.x, plate.end.y - 2), plate.end - Vector2(2, 2)]:
		draw_rect(Rect2(c + Vector2(1, 1), Vector2(1, 1)), STEEL_DARK.darkened(0.4))
	draw_rect(plate, STEEL_DARK.darkened(0.3), false, 1.0)
	# yellow and black stripes along the side you walk in from, then the gates
	var band := _edge_rect(r, 5.0)
	draw_rect(band, Color(0.08, 0.08, 0.08))
	var along := band.size.x > band.size.y
	var length := band.size.x if along else band.size.y
	var i := 0.0
	while i < length:
		var stripe := Rect2(band.position + (Vector2(i, 0) if along else Vector2(0, i)),
			Vector2(4, band.size.y) if along else Vector2(band.size.x, 4))
		draw_rect(stripe.intersection(band), HAZARD)
		i += 8.0
	if _gate > 0.0:
		# two panels slide in from both ends of the doorway and meet in the middle
		var half := length * 0.5 * _gate
		var a := Rect2(band.position, Vector2(half, band.size.y) if along else Vector2(band.size.x, half))
		var b_pos := band.end - (Vector2(half, band.size.y) if along else Vector2(band.size.x, half))
		var b := Rect2(b_pos, a.size)
		for p in [a, b]:
			draw_rect(p, GATE)
			draw_rect(p, STEEL_DARK, false, 1.0)


## The arrows in the middle of the floor ("up"), on their own glowing node.
func _draw_arrows() -> void:
	var col := ARROW
	if _blink and int(_t * 8.0) % 2 == 0:
		col = ARROW.darkened(0.6)
	var c := size * 0.5
	for k in 2:
		var tip := c + Vector2(0, -9 + k * 9)
		_arrows.draw_colored_polygon(PackedVector2Array([tip, tip + Vector2(8, 7),
			tip + Vector2(5, 7), tip + Vector2(0, 3), tip + Vector2(-5, 7), tip + Vector2(-8, 7)]), col)


## The strip `w` pixels wide along the entrance side of rect r.
func _edge_rect(r: Rect2, w: float) -> Rect2:
	match entrance:
		Vector2i(0, -1): return Rect2(r.position, Vector2(r.size.x, w))
		Vector2i(0, 1): return Rect2(Vector2(r.position.x, r.end.y - w), Vector2(r.size.x, w))
		Vector2i(-1, 0): return Rect2(r.position, Vector2(w, r.size.y))
		_: return Rect2(Vector2(r.end.x - w, r.position.y), Vector2(w, r.size.y))

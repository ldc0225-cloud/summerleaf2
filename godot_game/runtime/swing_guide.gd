extends Node2D
## A passive screen-space guide. It never steals a tap from the swing.
const Ride := preload("res://runtime/swing_ride.gd")
const Cue := Ride.Cue
const INK := Color("#18263a")
const PAPER := Color("#fff4d6")
const GOLD := Color("#ffd46e")
const BLUE := Color("#83dcff")
const GREEN := Color("#a0f392")
const GUIDE_RECT := Rect2(96, 174, 128, 36)
const BACK_X := 148.0
const FRONT_X := 209.0
const TRACK_Y := 192.0
var ride: Ride
var stage := Cue.NONE
var shell := StyleBoxFlat.new()

func _ready() -> void:
	shell.bg_color = Color("#172438ee")
	shell.border_color = Color("#fff4d6db")
	shell.set_border_width_all(1)
	shell.set_corner_radius_all(7)
	hide()

func update_for(current: Ride) -> void:
	ride = current
	stage = ride.cue() if is_instance_valid(ride) else Cue.NONE
	visible = stage != Cue.NONE
	if visible:
		queue_redraw()

func _arrow(at: Vector2, down: bool, tint: Color) -> void:
	var d := 1.0 if down else -1.0
	draw_line(at - Vector2(0, 6 * d), at + Vector2(0, 5 * d), tint, 3.0)
	draw_colored_polygon(PackedVector2Array([at + Vector2(-5, 2 * d), at + Vector2(5, 2 * d),
		at + Vector2(0, 8 * d)]), tint)

func _gesture(center: Vector2, tint: Color) -> void:
	# Tap = rhythmic arrows, press = down, hold = solid contact, release = up.
	draw_circle(center, 13.0, tint, true, -1.0, true)
	match stage:
		Cue.PUMP:
			var beat := int(ride.clock * 10.0) % 3
			for i in 3:
				var at := center + Vector2((i - 1) * 6, 0 if i == beat else -2)
				draw_line(at - Vector2(0, 4), at + Vector2(0, 1), INK, 1.5)
				draw_colored_polygon(PackedVector2Array([at + Vector2(-2.5, 0), at + Vector2(2.5, 0), at + Vector2(0, 5)]), INK)
		Cue.WAIT_BACK:
			draw_arc(center, 6, 0, TAU, 24, INK, 2.0, true)
			draw_polyline(PackedVector2Array([center + Vector2(0, -4), center, center + Vector2(3, 2)]), INK, 2.0, true)
		Cue.PRESS:
			_arrow(center - Vector2(0, 2), true, INK)
			draw_line(center + Vector2(-6, 8), center + Vector2(6, 8), INK, 2.0)
		Cue.HOLD:
			draw_arc(center, 7, 0, TAU, 24, INK, 2.0, true)
			draw_circle(center, 3.7, INK, true, -1.0, true)
		Cue.RELEASE:
			_arrow(center - Vector2(0, 1), false, INK)
			draw_line(center + Vector2(-6, 8), center + Vector2(6, 8), INK, 2.0)

func _draw() -> void:
	if not is_instance_valid(ride) or stage == Cue.NONE:
		return
	var tint := GOLD if stage in [Cue.PUMP, Cue.PRESS] else GREEN if stage == Cue.RELEASE else BLUE
	draw_style_box(shell, GUIDE_RECT)
	_gesture(Vector2(116, TRACK_Y), tint)
	var back := Vector2(BACK_X, TRACK_Y)
	var front := Vector2(FRONT_X, TRACK_Y)
	draw_line(back, front, Color("#657992"), 4.0, true)
	if stage == Cue.PUMP:
		var count := 5
		var filled := clampf(ride.power / maxf(0.01, ride.val("SWING_JUMP_POWER_THRESH")), 0.0, 1.0) * count
		for i in count:
			var slot := Rect2(back.lerp(front - Vector2(10, 0), float(i) / float(count - 1)) - Vector2(0, 4), Vector2(10, 8))
			draw_rect(slot, Color("#414f69"))
			var amount := clampf(filled - i, 0.0, 1.0)
			if amount > 0.0:
				draw_rect(Rect2(slot.position, Vector2(slot.size.x * amount, slot.size.y)), GOLD)
		return
	var target := back if stage in [Cue.WAIT_BACK, Cue.PRESS] else front
	for end: Vector2 in [back, front]:
		if end == target:
			draw_arc(end, 8.0, 0.0, TAU, 24, tint, 2.0, true)
		else:
			draw_circle(end, 3, Color("#657992"), true, -1.0, true)
	var point := back.lerp(front, clampf((ride.depth_ratio + 1.0) * 0.5, 0.0, 1.0))
	draw_circle(point, 5.0, INK, true, -1.0, true)
	draw_circle(point, 3.5, PAPER, true, -1.0, true)

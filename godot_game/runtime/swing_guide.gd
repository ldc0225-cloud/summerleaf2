extends Node2D
## Passive timing hints above all map art, below the menu and ordinary UI.
const Ride := preload("res://runtime/swing_ride.gd")
const Cue := Ride.Cue
const INK := Color("#292134")
const PAPER := Color("#fff5d5")
const GOLD := Color("#ffcc72")
const TOP := Vector2(262, 56)
const ARROW_START := Vector2(262, 77)
const ARROW_END := Vector2(262, 127)
const FADE_SEC := 0.29
const HAND := [
	Vector2(-6, 8), Vector2(-9, 2), Vector2(-11, -1), Vector2(-10, -4),
	Vector2(-7, -4), Vector2(-4, 0), Vector2(-4, -10), Vector2(-2, -13),
	Vector2(1, -13), Vector2(3, -11), Vector2(3, -5), Vector2(7, -5),
	Vector2(10, -2), Vector2(10, 4), Vector2(7, 10), Vector2(5, 12), Vector2(-4, 12),
]
var ride: Ride
var stage := Cue.NONE
var progress := 0.0
var fading_stage := Cue.NONE
var fading_progress := 0.0
var faded_at := 0.0
var fade_alpha := 0.0

func _ready() -> void:
	hide()

func _timed(value: int) -> bool:
	return value in [Cue.PRESS, Cue.HOLD, Cue.RELEASE]

func _front_peak() -> float:
	var hz := ride.val("SWING_HZ")
	return ceilf(ride.press_at * hz) / hz

func _arrow_progress() -> float:
	if ride.press_at < 0.0:
		return 0.0
	if ride._at_front():
		return 1.0
	var amp := ride.val("SWING_THETA0_RAD") * ride.power
	var ratio := ride.val("SWING_JUMP_RELEASE_FRAC")
	var gate := asin(clampf(ratio * sin(amp), -1.0, 1.0)) / amp if amp > 0.0001 else ratio
	var opens_at := _front_peak() - acos(clampf(gate, -1.0, 1.0)) / (TAU * ride.val("SWING_HZ"))
	return clampf((ride.clock - ride.press_at) / maxf(0.01, opens_at - ride.press_at), 0.0, 1.0)

func update_for(current: Ride) -> void:
	ride = current
	if not is_instance_valid(ride) or ride.state != Ride.State.RIDE:
		stage = Cue.NONE
		fading_stage = Cue.NONE
		fade_alpha = 0.0
		hide()
		return
	var next := ride.cue()
	# Missing the next front peak only dismisses the hint. Never invalidate
	# an input or change any of the original swing game's rules.
	var peak := _front_peak() if ride.press_at >= 0.0 else INF
	if ride.press_at >= 0.0 and ride.clock > peak and (not ride._at_front() or ride.clock > peak + 0.25 / ride.val("SWING_HZ")):
		next = Cue.WAIT_BACK
	if _timed(stage) and not _timed(next):
		fading_stage = stage
		fading_progress = progress
		faded_at = ride.clock
	elif _timed(next):
		fading_stage = Cue.NONE
	fade_alpha = 1.0 - smoothstep(0.0, FADE_SEC, ride.clock - faded_at) if _timed(fading_stage) else 0.0
	stage = next
	progress = _arrow_progress()
	visible = stage == Cue.PUMP or _timed(stage) or fade_alpha > 0.0
	if visible:
		queue_redraw()

func _hand(at: Vector2, size_: float, fill: Color, alpha: float) -> void:
	var contour := PackedVector2Array()
	for v: Vector2 in HAND:
		contour.append((at + v * size_).round())
	draw_colored_polygon(contour, Color(fill, alpha))
	contour.append(contour[0])
	draw_polyline(contour, Color(INK, alpha), 2.0, true)

func _timing(value: int, amount: float, alpha: float) -> void:
	_hand(TOP, 1.18, PAPER, alpha)
	if value not in [Cue.HOLD, Cue.RELEASE]:
		return
	var end := ARROW_START.lerp(ARROW_END, amount)
	if end.y - ARROW_START.y >= 3.0:
		draw_line(ARROW_START, end, Color(INK, alpha), 5.0, true)
		draw_line(ARROW_START, end, Color(GOLD, alpha), 2.5, true)
		var mark := PackedVector2Array([end + Vector2(-5, -5), end + Vector2(0, 1), end + Vector2(5, -5)])
		draw_polyline(mark, Color(INK, alpha), 5.0, true)
		draw_polyline(mark, Color(GOLD, alpha), 2.5, true)
	if value == Cue.RELEASE:
		var contact := end + Vector2(0, 17)
		draw_arc(contact, 11, 0.0, TAU, 24, Color(INK, alpha), 5.0, true)
		draw_arc(contact, 11, 0.0, TAU, 24, Color(PAPER, alpha), 2.5, true)
		draw_circle(contact, 3.5, Color(GOLD, alpha), true, -1.0, true)

func _draw() -> void:
	if not is_instance_valid(ride):
		return
	if _timed(stage):
		_timing(stage, progress, 1.0)
	elif fade_alpha > 0.0:
		_timing(fading_stage, fading_progress, fade_alpha)
	elif stage == Cue.PUMP:
		var raw: Vector2 = ride.game._world_to_hud(ride.lifted_point(ride.seat, ride.seat_height + 9.0))
		var at := Vector2(clampf(raw.x + 39.0, 22.0, 301.0), clampf(raw.y, 41.0, 217.0))
		var pulse := 0.5 + 0.5 * cos(ride.clock * TAU / 0.94)
		_hand(at, 0.72, PAPER, smoothstep(0.18, 0.72, pulse))

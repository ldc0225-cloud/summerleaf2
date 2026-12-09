extends Node2D
## Original screen-space water cues: world coordinates place the shapes, but
## their line widths and sizes do not grow with camera zoom or collapse in tilt.
const Fishing := preload("res://runtime/fishing.gd")
const Phase := Fishing.Phase
const GAUGE := Rect2(295, 76, 11, 88)
const GAUGE_FILL := Color8(118, 188, 238)
var game
var activity: Fishing
var track := StyleBoxFlat.new()
var fill := StyleBoxFlat.new()
var ring := PackedVector2Array()

func setup(host) -> void:
	game = host
	track.bg_color = Color8(38, 48, 62)
	track.border_color = Color8(70, 88, 108)
	track.set_border_width_all(1)
	track.set_corner_radius_all(3)
	fill.bg_color = GAUGE_FILL
	fill.set_corner_radius_all(2)
	for i in 32:
		ring.append(Vector2.from_angle(TAU * i / 32.0))
	hide()

func update_for(current: Fishing) -> void:
	activity = current
	visible = is_instance_valid(current)
	if visible:
		queue_redraw()

func gauge_fill(power: float) -> Rect2:
	var height := roundf(GAUGE.size.y * clampf(power, 0.0, 1.0))
	return Rect2(GAUGE.position.x + 2, GAUGE.end.y - height, GAUGE.size.x - 4, height)

func bobber_radius() -> float:
	if activity.phase == Phase.BITE:
		return 5.0 + floorf(absf(sin(activity.timer * 22.0)) * 2.0)
	return 5.0 if activity.phase == Phase.STRUGGLE else 4.0

func line_color() -> Color:
	match activity.phase:
		Phase.BITE:
			return Color8(200, 120, 100)
		Phase.REEL, Phase.STRUGGLE:
			var drag := clampf(1.0 - activity.stand.distance_to(activity.fish_point) / activity.original_distance, 0.0, 1.0)
			if activity.phase == Phase.STRUGGLE:
				drag = maxf(drag, 0.55 + 0.35 * absf(sin(activity.timer * 12.0)))
			return Color8(int(lerpf(88.0, 218.0, drag)), int(lerpf(158.0, 58.0, drag)), int(lerpf(228.0, 52.0, drag)))
	return Color8(200, 205, 215)

func _screen(at: Vector2) -> Vector2:
	return game._world_to_hud(at).round()

func _ellipse(at: Vector2, radii: Vector2, tint: Color) -> void:
	var polygon := PackedVector2Array()
	for unit in ring:
		polygon.append(at + unit * radii)
	draw_colored_polygon(polygon, tint)

func _draw() -> void:
	if not is_instance_valid(activity):
		return
	var phase := activity.phase
	var shake := activity.presentation_shake()
	for fish in activity.fish_pool:
		if fish.alpha <= 0.02:
			continue
		var shade := Vector3i(50, 72, 92)
		match fish.species.get("rarity", "common"):
			"uncommon": shade = Vector3i(60, 85, 110)
			"rare": shade = Vector3i(70, 95, 130)
		if fish == activity.hooked and phase in [Phase.BITE, Phase.REEL, Phase.STRUGGLE]:
			shade += Vector3i(25, 25, 25)
		var at := _screen(fish.pos + (shake if fish == activity.hooked else Vector2.ZERO))
		var size := Vector2(floorf(14.0 * fish.size), maxf(4.0, floorf(5.0 * fish.size)))
		_ellipse(at + Vector2(0.0, int(sin(fish.phase * 2.2) * 2.0)), size * 0.5,
			Color8(shade.x, shade.y, shade.z, int(fish.alpha * 255.0)))
	if phase not in [Phase.ARMED, Phase.CHARGE, Phase.WINDUP]:
		var rod: Vector2 = activity.rod_point_in_view() * Vector2(game.HUD_SIZE) / Vector2(game.view.size)
		var bobber := _screen(activity.bobber + shake)
		draw_line(rod.round(), bobber, line_color(), 2.0 if phase in [Phase.REEL, Phase.STRUGGLE] else 1.0)
		var hooked := phase in [Phase.BITE, Phase.REEL, Phase.STRUGGLE]
		draw_circle(bobber, bobber_radius(), Color8(240, 80, 70) if hooked else Color8(248, 248, 248))
	if phase in [Phase.REEL, Phase.STRUGGLE, Phase.WON]:
		var at := _screen(activity.fish_point + shake)
		_ellipse(at + Vector2(0.0, int(sin(activity.elapsed * 8.0) * 2.0)), Vector2(11.0, 5.0),
			Color8(255, 130, 90) if phase == Phase.STRUGGLE else Color8(100, 170, 230))
	if phase == Phase.CHARGE and activity.charging:
		draw_style_box(track, GAUGE)
		var filled := gauge_fill(activity.power_now())
		if filled.has_area():
			draw_style_box(fill, filled)

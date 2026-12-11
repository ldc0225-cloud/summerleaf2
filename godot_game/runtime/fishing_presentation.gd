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
var breath_bubble: Texture2D
var smile_bubble: Texture2D
var digits: Font

func setup(host) -> void:
	game = host
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	breath_bubble = game.data.texture("images/ui/speechbubble01/speechbubble01_0.png")
	smile_bubble = game.data.texture("images/ui/speechbubble04/speechbubble04_0.png")
	digits = game.data.font()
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
	if activity.arcade:
		_draw_arcade()
		return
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

func _ripples(at: Vector2, t: float, tint: Color, maximum: float = 21.0) -> void:
	for i in 3:
		var k := fposmod(t * 1.45 + float(i) * 0.31, 1.0)
		var radius := 3.0 + k * maximum
		var coords := PackedVector2Array()
		var color := Color(tint, tint.a * (1.0 - k) * 0.90)
		for u in ring:
			coords.append(at + u * Vector2(radius, radius * 0.39))
		coords.append(coords[0])
		draw_polyline(coords, color, 1.0, false)

func _fish_icon(at: Vector2, art: Dictionary, size: float, tint_alpha: float, silhouette := false) -> void:
	var hue := Color8(62, 100, 123, 210) if silhouette else Color(str(art.get("color", "#e2c07d")))
	hue.a *= tint_alpha
	var supplied: Texture2D = Fishing.fish_texture(game.data, art)
	if supplied != null:
		var bounds := Vector2(supplied.get_size())
		var drawn := (bounds * minf(24.0 / bounds.x, 15.0 / bounds.y) * size).round().max(Vector2.ONE)
		var color := Color(0.32, 0.52, 0.65, tint_alpha * 0.85) if silhouette else Color(1.0, 1.0, 1.0, tint_alpha)
		draw_texture_rect(supplied, Rect2((at - drawn * 0.5).round(), drawn), false, color)
		return
	var form := int(art.get("shape", 0))
	var length := 12.0 if form == 2 else (10.0 if form == 1 else 8.0)
	var breadth := 2.7 if form == 2 else (4.0 if form == 1 else 5.5)
	var tail := 4.0 if form != 2 else 2.8
	var outline := PackedVector2Array()
	for p in [Vector2(-length + 2, -breadth * 0.55), Vector2(-length - 4, -tail),
		Vector2(-length - 4, tail), Vector2(-length + 2, breadth * 0.55),
		Vector2(-1, breadth), Vector2(length - 2, breadth * 0.65),
		Vector2(length, 0), Vector2(length - 2, -breadth * 0.65), Vector2(0, -breadth)]:
		outline.append((at + p * size).round())
	draw_colored_polygon(outline, hue.darkened(0.25))
	var inner := PackedVector2Array()
	for p in [Vector2(-length + 2, 0), Vector2(-1, -breadth + 1.0),
		Vector2(length - 1.6, -1.0), Vector2(length - 1.6, 1.0),
		Vector2(0, breadth - 1.0)]:
		inner.append(at + p * size)
	draw_colored_polygon(inner, hue)
	if not silhouette:
		draw_rect(Rect2(at + Vector2(length * 0.53, -breadth * 0.32) * size, Vector2.ONE * maxf(1, size)), Color8(33, 50, 57, roundi(255.0 * tint_alpha)))
		draw_line(at + Vector2(-length * 0.41, -0.7) * size, at + Vector2(0, -breadth * 0.24) * size, hue.lightened(0.34), size, false)

func _badge(at: Vector2, stopping: bool) -> void:
	# Do not rely on red/green discrimination or reading speed.
	draw_circle(at, 10.0, Color8(25, 53, 66, 236))
	draw_arc(at, 9.0, 0, TAU, 20, Color8(255, 192, 150) if stopping else Color8(255, 230, 147), 1.3)
	if stopping:
		for i in [-3, 2]:
			draw_rect(Rect2(at + Vector2(i, -4), Vector2(2, 8)), Color8(255, 222, 180))
	else:
		draw_rect(Rect2(at + Vector2(-1, -5), Vector2(2, 6)), Color8(255, 242, 182))
		draw_rect(Rect2(at + Vector2(-1, 3), Vector2(2, 2)), Color8(255, 242, 182))

func _cast_gauge() -> void:
	var r := Rect2(43, 176, 234, 36)
	draw_style_box(track, r)
	var left := r.position.x + 5.0
	var width := r.size.x - 10.0
	var hues := [Color8(102, 118, 134), Color8(102, 118, 134), Color8(111, 223, 175),
		Color8(255, 218, 128), Color8(124, 204, 244)]
	var value := activity.power_now()
	var overflow := activity.charge_overflow()
	for i in 5:
		var start := left + width * float(Fishing.DEPTH_MARKS[i])
		var finish := left + width * float(Fishing.DEPTH_MARKS[i + 1])
		draw_rect(Rect2(start, 187, finish - start, 9), hues[i].darkened(0.42))
		var filled_to := left + width * minf(value, Fishing.DEPTH_MARKS[i + 1])
		if filled_to > start and not overflow:
			draw_rect(Rect2(start, 187, filled_to - start, 9), hues[i])
		if i > 1:
			draw_rect(Rect2(start, 185, 1, 13), Color8(222, 236, 235))
	for mark: int in [0, 40, 70, 80, 100]:
		var x := left + width * mark / 100.0
		var label := str(mark)
		draw_string(digits, Vector2(x - label.length() * 2.5, 207), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color8(232, 240, 245))
	# Mark the narrow special band with a star as well as its color.
	var star := Vector2(left + width * 0.75, 182)
	draw_line(star + Vector2(-3, 0), star + Vector2(3, 0), hues[3], 1.4)
	draw_line(star + Vector2(0, -3), star + Vector2(0, 3), hues[3], 1.4)
	if activity.charging:
		var at := Vector2(left + width * value, 191.0)
		if overflow:
			draw_line(at - Vector2(4, 5), at + Vector2(4, 5), Color8(255, 144, 130), 2)
			draw_line(at + Vector2(-4, 5), at + Vector2(4, -5), Color8(255, 144, 130), 2)
		else:
			draw_rect(Rect2(at - Vector2(1, 7), Vector2(2, 14)), Color.WHITE)

func _expression(happy: bool) -> void:
	var bubble := smile_bubble if happy else breath_bubble
	if bubble == null:
		return
	var actor = activity.fisher
	if not is_instance_valid(actor):
		return
	var base: Vector2 = actor.visual.to_global(Vector2.ZERO) * Vector2(game.HUD_SIZE) / Vector2(game.view.size)
	var y := clampf(base.y - 42.0, 12.0, 213.0)
	var at := Vector2(clampf(base.x - 30.0, 4.0, 292.0), y).round()
	draw_texture_rect(bubble, Rect2(at, Vector2(25, 17)), false)
	if not happy:
		var a := at + Vector2(8, 4)
		var b := at + Vector2(14, 5)
		var blue := Color8(67, 140, 202)
		draw_colored_polygon(PackedVector2Array([a + Vector2(2, 0), a + Vector2(4, 4),
			a + Vector2(3, 6), a + Vector2(1, 6), a + Vector2(0, 4)]), blue)
		draw_colored_polygon(PackedVector2Array([b + Vector2(2, 0), b + Vector2(4, 3),
			b + Vector2(3, 5), b + Vector2(1, 5), b + Vector2(0, 3)]), blue.lightened(0.11))

func _reel_meters(at: Vector2, stopping: bool) -> void:
	var top := Vector2(clampf(at.x - 28, 8, 256), clampf(at.y - 29, 44, 178))
	var track_rect := Rect2(top, Vector2(57, 6))
	draw_rect(track_rect, Color8(29, 56, 68, 239))
	var ratio := activity.reel_work
	draw_rect(Rect2(top + Vector2(1, 1), Vector2(55 * ratio, 4)), Color8(141, 241, 197))
	if activity.tension > 0.13:
		var strain := clampf(activity.tension / maxf(0.1, float(activity.cfg.get("tension_fail", 1.0))), 0.0, 1.0)
		draw_rect(Rect2(top + Vector2(0, 8), Vector2(57, 3)), Color8(29, 56, 68, 239))
		draw_rect(Rect2(top + Vector2(1, 9), Vector2(55 * strain, 1)), Color8(255, 157, 107))
	if stopping:
		_badge(top + Vector2(29, -13), true)

func _result_fx(won: bool) -> void:
	var ttl := activity.timer
	var at := _screen(activity.fx_point)
	if ttl < 0.94:
		_ripples(at, ttl, Color(0.81, 0.97, 1.0, 1.0 - ttl), 25.0 if won else 19.0)
		for i in (13 if won else 7):
			var angle := float(i) * TAU / (13.0 if won else 7.0)
			var step := (15.0 + float(i % 4) * 12.0) * ttl
			var dot := (at + Vector2(cos(angle) * step, sin(angle) * step * 0.48 - 55.0 * ttl * (0.87 - ttl))).round()
			var tint := Color(1, 0.92, 0.58, 1.0 - ttl) if won and i % 3 == 0 else Color(0.69, 0.91, 0.98, 1.0 - ttl)
			draw_rect(Rect2(dot, Vector2(2, 2)), tint)
			if won and i % 3 == 0:
				draw_line(dot + Vector2(-2, 1), dot + Vector2(3, 1), tint, 1)
				draw_line(dot + Vector2(1, -2), dot + Vector2(1, 3), tint, 1)
	if won and activity.hooked != null and ttl < 1.43:
		var k := clampf(ttl / 0.53, 0.0, 1.0)
		var launch := at + Vector2(14.0 + 5.0 * k, -13.0 - sin(k * PI) * 26.0)
		if ttl > 1.0:
			launch += Vector2(26, 19) * ((ttl - 1.0) / 0.43)
		_fish_icon(launch, activity.hooked.species, Fishing.fish_scale(activity.hooked.species) * 1.20, 1.0 - smoothstep(1.0, 1.43, ttl))
	elif not won and activity.hooked != null and ttl < 0.7:
		_fish_icon(at + Vector2(36, 13) * ttl, activity.hooked.species, 0.65, 1.0 - ttl / 0.7, true)

func _draw_arcade() -> void:
	var phase := activity.phase
	match phase:
		Phase.LOBBY, Phase.LOG, Phase.RANKS, Phase.SUMMARY:
			return
		Phase.WON, Phase.LOST:
			_result_fx(phase == Phase.WON)
			if phase == Phase.WON:
				_expression(true)
			return
		Phase.CHARGE:
			_cast_gauge()
			return
		Phase.WINDUP:
			return
	var shake := activity.presentation_shake() * 0.55
	var at := _screen(activity.bobber)
	var point := _screen(activity.bobber + shake)
	var rod: Vector2 = activity.rod_point_in_view() * Vector2(game.HUD_SIZE) / Vector2(game.view.size)
	draw_line(rod.round(), point, line_color(), 2.0 if phase in [Phase.REEL, Phase.STRUGGLE] else 1.0)
	draw_circle(point, 4.5, Color8(35, 59, 73))
	draw_circle(point - Vector2(0, 1), 3.1, Color8(250, 251, 239) if phase != Phase.BITE else Color8(255, 125, 91))
	draw_rect(Rect2(point - Vector2(1, 4), Vector2(2, 3)), Color8(248, 107, 80))
	match phase:
		Phase.WAIT:
			if activity.timer < 0.38 or (activity.timer > activity.bite_at - 0.46 and activity.timer < activity.bite_at - 0.14):
				_ripples(at, activity.timer, Color8(186, 226, 241, 210), 13.0)
			if activity.arc_target != null:
				_fish_icon(_screen(activity.arc_target.pos), activity.arc_target.species, activity.arc_target.size * 0.62, 1, true)
		Phase.BITE:
			_ripples(at, activity.timer, Color8(238, 249, 252), 19.0)
			_badge(at - Vector2(0, 20), false)
		Phase.REEL, Phase.STRUGGLE:
			var stop := phase == Phase.STRUGGLE
			var fish_at := _screen(activity.fish_point + shake)
			_fish_icon(fish_at, activity.hooked.species, activity.hooked.size * 0.62, 0.94)
			_expression(false)
			_reel_meters(fish_at, stop)
			if stop or activity.elapsed - activity.tap_flash_at < 0.16:
				_ripples(fish_at, activity.timer, Color8(215, 245, 251), 14.0 if stop else 7.0)

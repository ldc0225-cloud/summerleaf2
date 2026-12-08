extends Node2D
## Field fishing. The same pond layout and balance are used by both runtimes.
enum Phase { ARMED, CHARGE, WINDUP, CAST, WAIT, BITE, RETRIEVE, REEL, STRUGGLE, WON, LOST }

class Fish:
	var pos := Vector2.ZERO
	var dir := Vector2.ZERO
	var speed := 0.0
	var age := 0.0
	var life := 0.0
	var delay := 0.0
	var alpha := 0.0
	var turn_in := 0.0
	var turns := 0
	var leaving := false
	var species: Dictionary = {}
	var size := 1.0
	var phase := 0.0

const INSTRUCTIONS := [
	"화면이나 A를 눌러 낚시 시작", "짧게: 가까이 · 길게: 멀리", "찌를 던지는 중…", "찌를 던지는 중…",
	"물고기를 기다려… (누르면 찌 회수)", "입질! 빠르게 눌러!", "찌를 걷는 중…",
	"걸었다! 빠르게 연타!", "몸부림! 멈춰!", "낚시 성공!", "물고기가 도망갔다…",
]

var phase: Phase
var cfg: Dictionary
var rng := RandomNumberGenerator.new()
var fish_pool: Array[Fish] = []
var hooked: Fish
var water := Rect2()
var stand := Vector2.ZERO
var cast_dir := Vector2.RIGHT
var bobber := Vector2.ZERO
var fish_point := Vector2.ZERO
var line_from := Vector2.ZERO
var line_to := Vector2.ZERO
var original_distance := 24.0
var near_shore := 0.0
var timer := 0.0
var elapsed := 0.0
var charge := 0.0
var charging := false
var pull := 0.0
var tension := 0.0
var last_tap := -1.0
var win_flag := ""
var complete := false
var overlay := Sprite2D.new()
var overlay_sets: Dictionary = {}
var current_set: Array[Texture2D] = []
var adult := false
var ring := PackedVector2Array()

func setup(data, player, config: Dictionary, flag: String, await_tap: bool) -> void:
	cfg = config
	win_flag = flag
	var rect: Array = cfg["water_rect"]
	water = Rect2(float(rect[0]), float(rect[1]), float(rect[2]), float(rect[3]))
	var point: Array = cfg["stand"]
	stand = Vector2(float(point[0]), float(point[1]))
	cast_dir = {"left": Vector2.LEFT, "right": Vector2.RIGHT, "up": Vector2.UP, "down": Vector2.DOWN}.get(str(cfg.get("face", "down")), Vector2.DOWN)
	rng.randomize()
	for i in clampi(int(cfg.get("max_shadows", 4)), 2, 8):
		var fish := Fish.new()
		fish.delay = rng.randf_range(0.3, 2.5) + i * 0.8
		fish_pool.append(fish)
	for i in 16:
		ring.append(Vector2.from_angle(TAU * i / 16.0))
	var def: Dictionary = data.characters.get(player.actor_id, {})
	var body := str(def.get("body_type", "kid" if str(player.actor_id).ends_with("_k") else "adult"))
	adult = body in ["adult", "parent"]
	if body not in ["animal", "pet"]:
		var folder := "images/character/fishing_a/" if adult else "images/character/fishing_k/"
		for anim in ["idle", "idle2", "draw", "pull", "tension"]:
			overlay_sets[anim] = data.frames_in(folder + anim + "_fishing_left")
	player.clear_motion()
	player.position = stand
	player.previous = stand
	if not is_zero_approx(cast_dir.x):
		player.set_dir("right" if cast_dir.x > 0.0 else "left")
	player.visual.add_child(overlay)
	overlay.flip_h = cast_dir.x > 0.0
	overlay.z_index = 1
	_enter(Phase.ARMED if await_tap else Phase.CHARGE)
	bobber = stand

func close() -> void:
	if is_instance_valid(overlay):
		overlay.hide()
		overlay.queue_free()
	hide()
	queue_free()

func _f(key: String, fallback: float) -> float:
	return float(cfg.get(key, fallback))

func _enter(next: Phase) -> void:
	phase = next
	timer = 0.0
	var name := "idle"
	match phase:
		Phase.WINDUP: name = "draw"
		Phase.CAST, Phase.WAIT: name = "idle2"
		Phase.BITE, Phase.STRUGGLE: name = "tension"
		Phase.RETRIEVE, Phase.REEL: name = "pull"
	current_set.assign(overlay_sets.get(name, []))
	_update_overlay()

func _update_overlay() -> void:
	if current_set.is_empty():
		overlay.texture = null
		return
	var fps := 6.0 if phase in [Phase.ARMED, Phase.CHARGE, Phase.CAST, Phase.WAIT] else 8.0
	var frame := floori(timer * fps)
	frame = mini(frame, current_set.size() - 1) if phase == Phase.WINDUP else frame % current_set.size()
	var tex := current_set[frame]
	if tex != overlay.texture:
		overlay.texture = tex
		overlay.offset.y = -tex.get_height() * 0.5

func power_now() -> float:
	return clampf((charge - 0.07) / 0.78, 0.0, 1.0) if charging else 0.0

func input_down() -> void:
	match phase:
		Phase.ARMED, Phase.CHARGE:
			if phase == Phase.ARMED:
				_enter(Phase.CHARGE)
			if not charging:
				charging = true
				charge = 0.0
		Phase.WAIT:
			line_from = bobber
			_enter(Phase.RETRIEVE)
			line_to = _rod_tip()
		Phase.BITE:
			_enter(Phase.REEL)
			pull = 0.12
			tension = 0.1
			last_tap = -1.0
			fish_point = hooked.pos
			original_distance = maxf(24.0, stand.distance_to(fish_point))
			_set_cooldown()
		Phase.REEL:
			if elapsed - last_tap >= 0.042:
				last_tap = elapsed
				pull = minf(1.0, pull + _f("reel_tap_pull_gain", 0.058))
				tension = maxf(0.0, tension - _f("tension_tap_relief", 0.035))
				fish_point = fish_point.move_toward(stand, _f("reel_tap_step_base", 5.5) + _f("reel_tap_step_pull", 11.0) * pull)
				_sync_hook(0.4)
				if fish_point.distance_to(stand) <= _f("success_dist", 24.0):
					_enter(Phase.WON)
		Phase.STRUGGLE:
			tension += _f("tension_tap_penalty_struggle", 0.2)
			if tension >= _f("tension_fail", 1.0):
				_enter(Phase.LOST)

func input_up() -> void:
	if phase != Phase.CHARGE or not charging:
		return
	var distance := lerpf(_f("cast_near", 36.0), _f("cast_far", 116.0), power_now())
	charging = false
	var scatter := Vector2(-cast_dir.y * water.size.x, cast_dir.x * water.size.y) * rng.randf_range(-0.32, 0.32)
	line_to = _clamp_water(stand + cast_dir * distance + scatter, 6.0)
	if not is_zero_approx(cast_dir.x):
		line_to.y = clampf(line_to.y, maxf(water.position.y + 8.0, stand.y), maxf(water.end.y - 8.0, stand.y))
	_enter(Phase.WINDUP)

func _clamp_water(at: Vector2, margin: float) -> Vector2:
	var inset := Vector2.ONE * margin
	return at.clamp(water.position + inset, water.end - inset)

func _rod_tip() -> Vector2:
	if is_zero_approx(cast_dir.x):
		return stand + Vector2(6, -16.0 * cast_dir.y)
	var offset := Vector2(16, 6)
	var frame := floori(timer * 8.0) % 2
	match phase:
		Phase.CAST, Phase.WAIT: offset = Vector2(21, 30)
		Phase.BITE, Phase.STRUGGLE: offset = Vector2(26, 19) if frame == 0 else Vector2(22, 20)
		Phase.RETRIEVE, Phase.REEL: offset = Vector2(15, 40) if frame == 0 else Vector2(2, 44)
	return stand + Vector2(offset.x * cast_dir.x, -offset.y - (5.0 if adult and offset.y > 6.0 else 0.0))

func _pick_species() -> Dictionary:
	var table: Array = cfg.get("fish_types", [])
	var weight := 0.0
	for spec in table:
		weight += maxf(0.1, float(spec.get("weight", 1.0)))
	var choice := rng.randf() * weight
	for spec in table:
		choice -= maxf(0.1, float(spec.get("weight", 1.0)))
		if choice <= 0.0:
			return spec
	return {} if table.is_empty() else table.back()

func _leave(fish: Fish) -> void:
	fish.leaving = true
	fish.dir = Vector2.from_angle(rng.randf_range(0.35 * PI, 0.65 * PI))
	fish.speed = rng.randf_range(6.0, 14.0)

func _tick_fish(dt: float) -> void:
	var count := 0
	for fish in fish_pool:
		if fish.life > 0.0 and not fish.leaving:
			count += 1
	for fish in fish_pool:
		if fish == hooked:
			continue
		fish.phase += dt * 2.5
		if fish.life <= 0.0:
			fish.delay -= dt
			if fish.delay <= 0.0 and count < fish_pool.size() - 1:
				fish.species = _pick_species()
				fish.pos = water.position + water.size * Vector2(rng.randf_range(0.1, 0.9), rng.randf_range(0.2, 0.85))
				fish.life = rng.randf_range(float(fish.species.get("surface_min", 8.0)), float(fish.species.get("surface_max", 14.0)))
				fish.dir = Vector2.from_angle(rng.randf_range(0.0, TAU))
				fish.speed = rng.randf_range(10.0, 22.0)
				fish.size = rng.randf_range(0.8, 1.3)
				fish.turns = rng.randi_range(2, 3)
				fish.turn_in = rng.randf_range(0.6, 1.4)
				fish.age = 0.0
				fish.alpha = 0.0
				fish.leaving = false
				count += 1
		elif fish.leaving:
			fish.pos += fish.dir * fish.speed * dt * Vector2(1.0, 0.35)
			fish.alpha = maxf(0.0, fish.alpha - dt * 0.55)
			if fish.alpha <= 0.02:
				fish.life = 0.0
				fish.delay = rng.randf_range(2.0, 6.0)
		else:
			fish.age += dt
			fish.alpha = minf(1.0, fish.alpha + 2.2 * dt)
			fish.turn_in -= dt
			if fish.turn_in <= 0.0 and fish.turns > 0:
				fish.turns -= 1
				fish.turn_in = rng.randf_range(0.7, 1.8)
				fish.dir = Vector2.from_angle(rng.randf_range(0.0, TAU))
				fish.speed = rng.randf_range(8.0, 24.0)
			fish.pos = _clamp_water(fish.pos + fish.dir * fish.speed * dt, 6.0)
			if fish.age >= fish.life:
				_leave(fish)

func _try_bite() -> void:
	var nearest: Fish
	var distance := _f("hook_radius", 20.0)
	for fish in fish_pool:
		var gap := fish.pos.distance_to(bobber)
		if fish.life > 0.0 and not fish.leaving and fish.alpha > 0.02 and gap <= distance:
			nearest = fish
			distance = gap
	if nearest == null or rng.randf() > float(nearest.species.get("bite_chance", 0.5)):
		return
	hooked = nearest
	fish_point = hooked.pos
	var shore_fraction := maxf(0.0, (bobber - stand).dot(cast_dir)) / maxf(1.0, _f("cast_far", 116.0))
	near_shore = clampf(1.0 - shore_fraction / maxf(0.001, _f("near_shore_cast_ratio", 0.45)), 0.0, 1.0)
	_enter(Phase.BITE)

var struggle_at := 0.0
func _set_cooldown() -> void:
	struggle_at = rng.randf_range(_f("struggle_cooldown_min", 0.8), _f("struggle_cooldown_max", 1.4)) * maxf(0.22, 1.0 - _f("struggle_near_shore_freq", 0.55) * near_shore)

func _sync_hook(factor: float) -> void:
	hooked.pos = fish_point
	bobber = bobber.lerp(fish_point, factor)

func tick(dt: float) -> void:
	timer += dt
	elapsed += dt
	if phase != Phase.CAST:
		_tick_fish(dt)
	match phase:
		Phase.CHARGE:
			if charging:
				charge += dt
		Phase.WINDUP:
			if timer >= float(current_set.size()) / 8.0:
				_enter(Phase.CAST)
				line_from = _rod_tip()
				bobber = line_from
		Phase.CAST, Phase.RETRIEVE:
			var ratio := minf(1.0, timer / (0.42 if phase == Phase.CAST else 0.32))
			bobber = line_from.lerp(line_to, smoothstep(0.0, 1.0, ratio))
			if ratio >= 1.0:
				_enter(Phase.WAIT if phase == Phase.CAST else Phase.CHARGE)
		Phase.WAIT:
			_try_bite()
		Phase.BITE:
			hooked.pos = bobber + Vector2(0, 4)
			if timer >= _f("bite_shake_sec", 0.95):
				_leave(hooked)
				hooked = null
				_enter(Phase.WAIT)
		Phase.REEL:
			tension = maxf(0.0, tension - dt * _f("tension_decay_reel", 0.07))
			pull = maxf(0.0, pull - dt * _f("reel_pull_decay", 0.028))
			var drift := dt * _f("reel_fish_drift_back", 0.012)
			fish_point = Vector2(lerpf(fish_point.x, stand.x, drift), lerpf(fish_point.y, stand.y, drift * 0.85))
			_sync_hook(0.35)
			if timer >= struggle_at:
				_enter(Phase.STRUGGLE)
				struggle_at = rng.randf_range(_f("struggle_duration_min", 0.9), _f("struggle_duration_max", 1.6))
		Phase.STRUGGLE:
			fish_point = _clamp_water(fish_point + stand.direction_to(fish_point) * _f("struggle_drift_speed", 14.0) * dt, 4.0)
			_sync_hook(0.58)
			tension += dt * _f("tension_build_struggle", 0.1)
			if tension >= _f("tension_fail", 1.0):
				_enter(Phase.LOST)
			elif timer >= struggle_at:
				_enter(Phase.REEL)
				tension = maxf(0.0, tension - 0.22)
				_set_cooldown()
		Phase.WON, Phase.LOST:
			complete = timer >= (1.4 if phase == Phase.WON else 1.1)
	_update_overlay()
	queue_redraw()

func _shake() -> Vector2:
	if phase == Phase.BITE:
		return Vector2(sin(timer * 22.0) * 7.0, 0.0)
	if phase == Phase.STRUGGLE:
		return Vector2(sin(timer * 41.0) * 4.5 + cos(timer * 53.0) * 2.5,
			sin(timer * 37.0) * 4.0 + cos(timer * 49.0) * 2.0)
	return Vector2.ZERO

func _ellipse(at: Vector2, radius: Vector2, color: Color) -> void:
	var polygon := PackedVector2Array()
	for point in ring:
		polygon.append(at + point * radius)
	draw_colored_polygon(polygon, color)

func _draw() -> void:
	var shake := _shake()
	for fish in fish_pool:
		if fish.alpha <= 0.02:
			continue
		var tone := Color("#465f82") if fish.species.get("rarity") == "rare" else Color("#32485c")
		if fish == hooked:
			tone = tone.lightened(0.12)
		tone.a = fish.alpha
		var at := fish.pos + Vector2(0.0, sin(fish.phase * 2.2) * 2.0)
		_ellipse(at + (shake if fish == hooked else Vector2.ZERO), Vector2(7.0, 2.5) * fish.size, tone)
	if phase not in [Phase.ARMED, Phase.CHARGE, Phase.WINDUP]:
		var line_color := Color("#c8cdd7")
		if phase in [Phase.REEL, Phase.STRUGGLE]:
			var drag := clampf(1.0 - stand.distance_to(fish_point) / original_distance, 0.0, 1.0)
			if phase == Phase.STRUGGLE:
				drag = maxf(drag, 0.55 + 0.35 * absf(sin(timer * 12.0)))
			line_color = Color("#589ee4").lerp(Color("#da3a34"), drag)
		draw_line(_rod_tip(), bobber + shake, line_color, 2.0 if phase in [Phase.REEL, Phase.STRUGGLE] else 1.0)
		var biting := phase in [Phase.BITE, Phase.REEL, Phase.STRUGGLE]
		draw_circle(bobber + shake, 4.0 if not biting else 5.0, Color("#f05046") if biting else Color.WHITE)
	if phase in [Phase.REEL, Phase.STRUGGLE, Phase.WON]:
		_ellipse(fish_point + shake, Vector2(11, 5), Color("#ff825a") if phase == Phase.STRUGGLE else Color("#64aae6"))

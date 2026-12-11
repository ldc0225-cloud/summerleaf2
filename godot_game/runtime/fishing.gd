extends Node2D
signal sound_requested(cue: String)
## Shared field fishing and the standalone, repeated-cast pond game.
enum Phase { ARMED, CHARGE, WINDUP, CAST, WAIT, BITE, RETRIEVE, REEL, STRUGGLE, WON, LOST, LOBBY, LOG, SUMMARY, RANKS }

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
	"화면을 눌러 낚시를 시작", "짧게: 가까이 · 길게: 멀리", "찌를 던지는 중…", "찌를 던지는 중…",
	"물고기를 기다려… (탭: 찌 회수)", "입질! 빠르게 탭!", "찌를 걷는 중…",
	"걸었다! 빠르게 연타!", "몸부림! 멈춰!", "잡았다!", "물고기가 도망갔다…",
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
const CAST_LIMIT := 5
const CATCH_GOAL := 3
const CAST_BONUS := 90
const CAST_MAX_HOLD := 0.70
const DEPTH_MARKS := [0.0, 0.30, 0.40, 0.70, 0.80, 1.0]
const ZONES := ["small", "special", "big"]
const ZONE_NAMES := {"small": "작은 물고기", "special": "스페셜 물고기", "big": "큰 물고기"}
const SHALLOWS_SEC := 1.05
var rank_back := Phase.LOBBY
var log_page := 0
var overcharged_last := false
var reel_work := 0.0
var hook_origin := Vector2.ZERO
var hook_landing := Vector2.ZERO
var fisher: Node2D
var arcade := false
var pond_id := ""
var difficulty := "easy"
var mode := "free"
var casts := 0
var catches := 0
var points := 0
var best := 0
var new_best := false
var round_recorded := false
var board: Array = []
var journal: Dictionary = {}
var pending_catch: Dictionary = {}
var last_catch: Dictionary = {}
var cast_power := 0.0
var bite_at := 0.0
var perfect := false
var streak := 0
var distinct: Dictionary = {}
var result_reason := ""
var arc_target: Fish
var log_back := Phase.LOBBY
var fx_point := Vector2.ZERO
var tap_flash_at := -100.0
var hook_at := 0.0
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
var overlay_pose := "idle"
var overlay_frame := 0
const ROD_OFFSETS := {
	"idle2": [Vector2(21, 30)],
	"pull": [Vector2(15, 40), Vector2(2, 44)],
	"tension": [Vector2(26, 19), Vector2(22, 20)],
}

func setup(data, player, config: Dictionary, flag: String, await_tap: bool, casual_pond := "") -> void:
	cfg = config
	fisher = player
	win_flag = flag
	pond_id = casual_pond
	arcade = not pond_id.is_empty()
	var rect: Array = cfg["water_rect"]
	water = Rect2(float(rect[0]), float(rect[1]), float(rect[2]), float(rect[3]))
	var point: Array = cfg["stand"]
	stand = Vector2(float(point[0]), float(point[1]))
	cast_dir = {"left": Vector2.LEFT, "right": Vector2.RIGHT, "up": Vector2.UP, "down": Vector2.DOWN}.get(str(cfg.get("face", "down")), Vector2.DOWN)
	rng.randomize()
	for i in (0 if arcade else clampi(int(cfg.get("max_shadows", 4)), 2, 8)):
		var fish := Fish.new()
		fish.delay = rng.randf_range(0.3, 2.5) + i * 0.8
		fish_pool.append(fish)
	var def: Dictionary = data.characters.get(player.actor_id, {})
	var body := str(def.get("body_type", def.get("type", "kid" if str(player.actor_id).ends_with("_k") else "adult")))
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
	_enter(Phase.LOBBY if arcade else (Phase.ARMED if await_tap else Phase.CHARGE))
	bobber = stand

func close() -> void:
	_set_cheer_height(0.0)
	if is_instance_valid(overlay):
		overlay.hide()
		overlay.queue_free()
	hide()
	queue_free()

func _f(key: String, fallback: float) -> float:
	return float(cfg.get(key, fallback))

func _enter(next: Phase) -> void:
	var previous := phase
	phase = next
	if previous == Phase.WON and next != Phase.WON:
		_set_cheer_height(0.0)
	match next:
		Phase.CAST: sound_requested.emit("whoosh")
		Phase.WAIT:
			if previous == Phase.CAST:
				sound_requested.emit("water_drop")
		Phase.BITE: sound_requested.emit("fish_bite")
		Phase.REEL:
			if previous == Phase.BITE:
				sound_requested.emit("fish_tug")
		Phase.STRUGGLE: sound_requested.emit("fish_tug")
		Phase.WON: sound_requested.emit("fish_catch")
		Phase.LOST:
			if hooked != null or not arcade:
				sound_requested.emit("fish_escape")
		Phase.SUMMARY:
			if previous not in [Phase.LOG, Phase.RANKS]:
				sound_requested.emit("game_finish")
	timer = 0.0
	overlay_pose = "idle"
	match phase:
		Phase.WINDUP: overlay_pose = "draw"
		Phase.CAST, Phase.WAIT: overlay_pose = "idle2"
		Phase.BITE, Phase.STRUGGLE: overlay_pose = "tension"
		Phase.RETRIEVE, Phase.REEL: overlay_pose = "pull"
		Phase.WON: overlay_pose = "cheer" if arcade else "pull"
	overlay_frame = 0
	current_set.assign(overlay_sets.get(overlay_pose, []))
	_update_overlay()

func _update_overlay() -> void:
	if current_set.is_empty():
		overlay.texture = null
		return
	var fps := 6.0 if phase in [Phase.ARMED, Phase.CHARGE, Phase.CAST, Phase.WAIT] else 8.0
	var frame := floori(timer * fps)
	if arcade and phase == Phase.REEL:
		frame = 1 if elapsed - tap_flash_at < 0.13 else 0
	overlay_frame = mini(frame, current_set.size() - 1) if phase == Phase.WINDUP else frame % current_set.size()
	var tex := current_set[overlay_frame]
	if tex != overlay.texture:
		overlay.texture = tex
		overlay.offset.y = -tex.get_height() * 0.5

func power_now() -> float:
	if not charging:
		return 0.0
	if not arcade:
		return clampf((charge - 0.07) / 0.78, 0.0, 1.0)
	# Faster overall, but give the narrow 70–80% zone enough time on a touch screen.
	if charge < 0.15:
		return remap(charge, 0.0, 0.15, 0.0, 0.40)
	if charge < 0.35:
		return remap(charge, 0.15, 0.35, 0.40, 0.70)
	if charge < 0.52:
		return remap(charge, 0.35, 0.52, 0.70, 0.80)
	return clampf(remap(charge, 0.52, CAST_MAX_HOLD, 0.80, 1.0), 0.80, 1.0)

func charge_overflow() -> bool:
	return arcade and charging and charge > CAST_MAX_HOLD + 0.000001

static func depth_zone(depth: float) -> String:
	if depth < DEPTH_MARKS[2] or depth > 1.0:
		return ""
	if depth < DEPTH_MARKS[3]:
		return "small"
	if depth < DEPTH_MARKS[4]:
		return "special"
	return "big"

func round_ended() -> bool:
	return arcade and mode == "cup" and (casts >= CAST_LIMIT or catches >= CATCH_GOAL)

func cast_bonus() -> int:
	return (CAST_LIMIT - casts) * CAST_BONUS if mode == "cup" and catches >= CATCH_GOAL else 0

static func score_precedes(a: Dictionary, b: Dictionary) -> bool:
	if int(a["score"]) != int(b["score"]):
		return int(a["score"]) > int(b["score"])
	if int(a.get("fish", 0)) != int(b.get("fish", 0)):
		return int(a.get("fish", 0)) > int(b.get("fish", 0))
	return int(a.get("casts", CAST_LIMIT)) < int(b.get("casts", CAST_LIMIT))

func total_score() -> int:
	return points + cast_bonus()

func _set_cheer_height(height: float) -> void:
	if arcade and is_instance_valid(fisher):
		fisher.ground_jump = height
		fisher.refresh_height()

func cheer_height() -> float:
	if phase != Phase.WON or not arcade:
		return 0.0
	var t := maxf(0.0, timer - 0.09)
	if t < 0.40:
		return sin(PI * t / 0.40) * 15.0
	if t < 0.79:
		return sin(PI * (t - 0.40) / 0.39) * 9.0
	return 0.0

static func fish_sprite_path(spec: Dictionary) -> String:
	var id := str(spec.get("id", ""))
	if not id.is_valid_identifier():
		return ""
	var custom := str(spec.get("sprite", "")).trim_prefix("assets/")
	if custom.begins_with("images/") and ".." not in custom.split("/") and custom.get_extension().to_lower() == "png":
		return custom
	return "images/object/fishing_fish/%s.png" % id

static func fish_texture(data, spec: Dictionary) -> Texture2D:
	return data.texture(fish_sprite_path(spec))

func fish_catalog() -> Array:
	return cfg.get("arcade_fish_types", [])

func start_round() -> void:
	casts = 0
	catches = 0
	points = 0
	streak = 0
	distinct.clear()
	new_best = false
	round_recorded = false
	pending_catch.clear()
	last_catch.clear()
	sound_requested.emit("game_start")
	_prepare_cast()

func _prepare_cast() -> void:
	hooked = null
	arc_target = null
	tension = 0.0
	perfect = false
	result_reason = ""
	overcharged_last = false
	reel_work = 0.0
	bobber = stand
	charging = false
	charge = 0.0
	_enter(Phase.CHARGE)

func next_cast() -> void:
	if phase not in [Phase.WON, Phase.LOST]:
		return
	if round_ended():
		_enter(Phase.SUMMARY)
	else:
		_prepare_cast()

func open_log() -> void:
	if phase in [Phase.LOBBY, Phase.SUMMARY]:
		log_back = phase
		log_page = 0
		_enter(Phase.LOG)

func close_log() -> void:
	if phase == Phase.LOG:
		_enter(log_back)

func open_ranks() -> void:
	if phase in [Phase.LOBBY, Phase.SUMMARY]:
		rank_back = phase
		_enter(Phase.RANKS)

func close_ranks() -> void:
	if phase == Phase.RANKS:
		_enter(rank_back)

func copy_arcade_settings(saved: Dictionary) -> void:
	var stored_mode := str(saved.get("mode", "free"))
	var stored_difficulty := str(saved.get("difficulty", "easy"))
	mode = stored_mode if stored_mode in ["free", "cup"] else "free"
	difficulty = stored_difficulty if stored_difficulty in ["easy", "hard"] else "easy"

func _arcade_wait() -> void:
	var spec := pick_arcade_species(cast_power)
	if spec.is_empty():
		arc_target = null
		return
	arc_target = Fish.new()
	arc_target.species = spec
	arc_target.pos = bobber
	arc_target.phase = rng.randf_range(0.0, TAU)
	arc_target.size = fish_scale(spec)
	arc_target.alpha = 1.0
	bite_at = rng.randf_range(1.3, 2.7) if difficulty == "easy" else rng.randf_range(1.1, 2.6)
	_update_arcade_swim()

func cast_axis(depth: float) -> float:
	var near := _clamp_water(stand + cast_dir * _f("cast_near", 36.0), 6.0)
	var far := _clamp_water(stand + cast_dir * _f("cast_far", 116.0), 6.0)
	return lerpf(near.dot(cast_dir), far.dot(cast_dir), depth)

func _update_arcade_swim() -> void:
	var zone: String = arc_target.species["zone"]
	var index := ZONES.find(zone) + 2
	var spin := arc_target.phase + timer * 3.1
	var glide := 1.0 - smoothstep(0.61, 1.0, timer / maxf(0.01, bite_at))
	var sideways := cos(spin) * 12.0 * glide
	var offset := cast_dir * (sin(spin) * 8.0 * glide) + cast_dir.orthogonal() * sideways
	var pos := _clamp_water(bobber + offset, 6.0)
	var axis := clampf(pos.dot(cast_dir), cast_axis(DEPTH_MARKS[index]), cast_axis(DEPTH_MARKS[index + 1]))
	arc_target.pos = pos + cast_dir * (axis - pos.dot(cast_dir))

func _tug_grade() -> int:
	if hooked == null:
		return 0
	match str(hooked.species.get("zone", "")):
		"big": return 1
		"special": return 2
	return 0

static func fish_scale(spec: Dictionary) -> float:
	match spec.get("zone", ""):
		"small": return 0.80
		"big": return 1.35
	return 1.0

func pick_arcade_species(power: float) -> Dictionary:
	var zone := depth_zone(power)
	if zone.is_empty():
		return {}
	var available: Array[Dictionary] = []
	var source := rng
	if mode == "cup":
		# Same attempt and zone yield the same fish; the tug rhythm still varies.
		source = RandomNumberGenerator.new()
		source.seed = 1729 + casts * 641 + ZONES.find(zone) * 137 + (3851 if difficulty == "hard" else 0)
	var total := 0.0
	for spec in fish_catalog():
		if str(spec.get("zone", "")) == zone:
			available.append(spec)
			total += float(spec.get("weight", 1))
	if available.is_empty():
		return {}
	var pick := source.randf() * total
	for spec in available:
		pick -= float(spec.get("weight", 1))
		if pick <= 0.0:
			return spec
	return available.back()

func bite_window() -> float:
	if not arcade:
		return _f("bite_shake_sec", 0.95)
	return 2.6 if difficulty == "easy" else 1.65

func _arcade_size(spec: Dictionary) -> int:
	var bounds: Array = spec.get("cm", [10, 21])
	if mode == "cup":
		var fixed := RandomNumberGenerator.new()
		fixed.seed = 5297 + casts * 313 + (743 if difficulty == "hard" else 0)
		return fixed.randi_range(int(bounds[0]), int(bounds[1]))
	return rng.randi_range(int(bounds[0]), int(bounds[1]))

func _land_fish() -> void:
	if arcade:
		var spec: Dictionary = hooked.species
		var id := str(spec.get("id", "crucian"))
		var first := not journal.has(id)
		var cm := _arcade_size(spec)
		var fresh := not distinct.has(id)
		distinct[id] = true
		streak += 1
		var earned := int(spec.get("score", 90)) + cm
		if mode == "cup":
			earned += (40 if fresh else 0) + (25 if perfect else 0) + 15 * mini(streak - 1, 4)
		var row: Dictionary = journal.get(id, {})
		journal[id] = {"count": int(row.get("count", 0)) + 1, "best_cm": maxi(cm, int(row.get("best_cm", 0)))}
		points += earned
		catches += 1
		last_catch = {"id": id, "cm": cm, "score": earned, "new": first, "perfect": perfect, "streak": streak, "variety": fresh}
		pending_catch = last_catch.duplicate()
		fx_point = _clamp_water(fish_point, 3.0)
		hooked.alpha = 0.0
	_enter(Phase.WON)

func _lose_fish(reason: String) -> void:
	if arcade:
		result_reason = reason
		fx_point = bobber
		streak = 0
	_enter(Phase.LOST)

func caption() -> String:
	if charging:
		if charge_overflow():
			return "너무 오래 눌렀어요. 떼고 다시!"
		var zone := depth_zone(power_now())
		var label := "입질 없는 얕은 물" if zone.is_empty() else str(ZONE_NAMES[zone])
		return "%d%%  ·  %s" % [floori(power_now() * 100.0 + 0.0001), label]
	match phase:
		Phase.CHARGE:
			return "던지지 않았어요. 다시 눌러요." if overcharged_last else "꾹 누르고, 물고기 구간에서 떼요"
		Phase.WAIT: return "여긴 물고기가 없어요" if arc_target == null else "찌가 쏙! 들어갈 때 눌러요"
		Phase.BITE: return "!  물었어요!  지금 톡"
		Phase.REEL: return "톡, 톡!  줄을 감아요"
		Phase.STRUGGLE: return "멈춰!  줄을 쉬게 해요"
	return ""

func input_down() -> void:
	match phase:
		Phase.ARMED, Phase.CHARGE:
			if phase == Phase.ARMED:
				_enter(Phase.CHARGE)
			if not charging:
				charging = true
				charge = 0.0
				overcharged_last = false
		Phase.WAIT:
			if arcade:
				return  # Teasing ripples never punish an early tap.
			line_from = bobber
			_enter(Phase.RETRIEVE)
			line_to = _rod_tip()
		Phase.BITE:
			perfect = arcade and timer <= 0.55
			hook_at = elapsed
			_enter(Phase.REEL)
			pull = 0.12
			tension = 0.1
			last_tap = -1.0
			fish_point = hooked.pos
			original_distance = maxf(24.0, stand.distance_to(fish_point))
			if arcade:
				hook_origin = fish_point
				hook_landing = stand + stand.direction_to(hook_origin) * _f("success_dist", 24.0)
				reel_work = 0.0
			_set_cooldown()
		Phase.REEL:
			if elapsed - last_tap >= 0.042:
				last_tap = elapsed
				pull = minf(1.0, pull + _f("reel_tap_pull_gain", 0.058))
				tension = maxf(0.0, tension - _f("tension_tap_relief", 0.035))
				var step := _f("reel_tap_step_base", 5.5) + _f("reel_tap_step_pull", 11.0) * pull
				if arcade:
					var resistance := maxf(0.70, float(hooked.species.get("fight", 1.0)))
					reel_work = minf(1.0, reel_work + (0.073 if difficulty == "easy" else 0.062) / resistance)
					fish_point = hook_origin.lerp(hook_landing, reel_work)
				else:
					fish_point = fish_point.move_toward(stand, step)
				_sync_hook(0.4)
				tap_flash_at = elapsed
				if (reel_work >= 1.0 if arcade else fish_point.distance_to(stand) <= _f("success_dist", 24.0)):
					_land_fish()
		Phase.STRUGGLE:
			if not arcade or elapsed - last_tap >= 0.13:
				last_tap = elapsed
				tension += ((0.16 if difficulty == "easy" else 0.245) + 0.035 * _tug_grade()) if arcade else _f("tension_tap_penalty_struggle", 0.2)
				if tension >= _f("tension_fail", 1.0):
					_lose_fish("줄이 팽팽해졌어요!")

func input_up() -> void:
	if phase != Phase.CHARGE or not charging:
		return
	if charge_overflow():
		charging = false
		charge = 0.0
		overcharged_last = true
		return
	cast_power = power_now()
	var distance := lerpf(_f("cast_near", 36.0), _f("cast_far", 116.0), cast_power)
	charging = false
	if arcade:
		casts += 1
	var scatter := Vector2(-cast_dir.y * water.size.x, cast_dir.x * water.size.y) * rng.randf_range(-0.32, 0.32)
	line_to = _clamp_water(stand + cast_dir * distance + scatter, 6.0)
	if not is_zero_approx(cast_dir.x):
		line_to.y = clampf(line_to.y, maxf(water.position.y + 8.0, stand.y), maxf(water.end.y - 8.0, stand.y))
	if arcade:
		# Measure the actual longitudinal landing across the available water,
		# not the requested range before clamping. Scatter is perpendicular.
		var projected := cast_axis(cast_power)
		line_to += cast_dir * (projected - line_to.dot(cast_dir))
	_enter(Phase.WINDUP)

func _clamp_water(at: Vector2, margin: float) -> Vector2:
	var inset := Vector2.ONE * margin
	return at.clamp(water.position + inset, water.end - inset)

func rod_offset() -> Vector2:
	if is_zero_approx(cast_dir.x):
		return Vector2(6.0, -16.0 * cast_dir.y)
	var offsets: Array = ROD_OFFSETS.get(overlay_pose, [])
	if offsets.is_empty():
		return Vector2(16.0 * cast_dir.x, -6.0)
	var offset: Vector2 = offsets[mini(overlay_frame, offsets.size() - 1)]
	return Vector2(offset.x * cast_dir.x, -offset.y - (5.0 if adult else 0.0))

func _rod_tip() -> Vector2:
	return stand + rod_offset()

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
	if arcade:
		var fight := float(hooked.species.get("fight", 1.0))
		var interval := rng.randf_range(0.95, 2.15) if difficulty == "easy" else rng.randf_range(0.78, 1.78)
		struggle_at = clampf(interval / fight, 0.56, 2.8)
		return
	struggle_at = rng.randf_range(_f("struggle_cooldown_min", 0.8), _f("struggle_cooldown_max", 1.4)) * maxf(0.22, 1.0 - _f("struggle_near_shore_freq", 0.55) * near_shore)

func _sync_hook(factor: float) -> void:
	hooked.pos = fish_point
	bobber = bobber.lerp(fish_point, factor)

func tick(dt: float) -> void:
	timer += dt
	elapsed += dt
	if not arcade and phase != Phase.CAST:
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
				if arcade and phase == Phase.WAIT:
					_arcade_wait()
		Phase.WAIT:
			if arcade:
				if arc_target == null:
					if timer >= SHALLOWS_SEC:
						_lose_fish("얕은 물엔 물고기가 없어요")
					return
				_update_arcade_swim()
				if timer >= bite_at:
					hooked = arc_target
					hooked.pos = bobber + Vector2(0, 4)
					fish_point = hooked.pos
					_enter(Phase.BITE)
			else:
				_try_bite()
		Phase.BITE:
			hooked.pos = bobber + Vector2(0, 4)
			if timer >= bite_window():
				if arcade:
					_lose_fish("입질을 놓쳤어요!")
				else:
					sound_requested.emit("fish_escape")
					_leave(hooked)
					hooked = null
					_enter(Phase.WAIT)
		Phase.REEL:
			if arcade and elapsed - hook_at >= (32.0 if difficulty == "easy" else 27.0):
				_lose_fish("물고기가 헤엄쳐 갔어요!")
				return
			tension = maxf(0.0, tension - dt * _f("tension_decay_reel", 0.07))
			pull = maxf(0.0, pull - dt * _f("reel_pull_decay", 0.028))
			if not arcade:
				var drift := dt * _f("reel_fish_drift_back", 0.012)
				fish_point = Vector2(lerpf(fish_point.x, stand.x, drift), lerpf(fish_point.y, stand.y, drift * 0.85))
			_sync_hook(0.35)
			if timer >= struggle_at:
				_enter(Phase.STRUGGLE)
				if arcade:
					var duration := rng.randf_range(0.58, 0.92) if difficulty == "easy" else rng.randf_range(0.70, 1.16)
					struggle_at = duration + 0.14 * _tug_grade()
				else:
					struggle_at = rng.randf_range(_f("struggle_duration_min", 0.9), _f("struggle_duration_max", 1.6))
		Phase.STRUGGLE:
			if arcade:
				reel_work = maxf(0.0, reel_work - dt * ((0.018 if difficulty == "easy" else 0.028) + 0.009 * _tug_grade()))
				fish_point = hook_origin.lerp(hook_landing, reel_work)
			else:
				var retreat := fish_point + stand.direction_to(fish_point) * _f("struggle_drift_speed", 14.0) * dt
				fish_point = _clamp_water(retreat, 4.0)
			_sync_hook(0.58)
			if arcade:
				tension = maxf(0.0, tension - dt * 0.40)
			else:
				tension += dt * _f("tension_build_struggle", 0.1)
			if tension >= _f("tension_fail", 1.0):
				_lose_fish("줄이 팽팽해졌어요!")
			elif timer >= struggle_at:
				_enter(Phase.REEL)
				tension = maxf(0.0, tension - 0.22)
				_set_cooldown()
		Phase.WON, Phase.LOST:
			complete = not arcade and timer >= (1.4 if phase == Phase.WON else 1.1)
			_set_cheer_height(cheer_height())
	_update_overlay()

func presentation_shake() -> Vector2:
	if phase == Phase.BITE:
		return Vector2(sin(timer * 22.0) * 7.0, 0.0)
	if phase == Phase.STRUGGLE:
		var force := 1.0 + (0.23 * _tug_grade() if arcade else 0.0)
		return Vector2(sin(timer * 41.0) * 4.5 + cos(timer * 53.0) * 2.5,
			sin(timer * 37.0) * 4.0 + cos(timer * 49.0) * 2.0) * force
	return Vector2.ZERO

func rod_point_in_view() -> Vector2:
	# Same transform as the visible rod sprite, including the field's
	# upright-sprite compensation when the water plane is sheared or tilted.
	return overlay.global_transform * rod_offset()

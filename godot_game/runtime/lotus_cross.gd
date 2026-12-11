extends Node2D
signal sound_requested(cue: String)
## The same leaves remain visible before, during and after crossing.
const Legacy := preload("res://runtime/legacy_data.gd")
enum State { IDLE, ENTER, PLAY, EXIT, FINISHED }
const INVALID := Vector2i(-1, -1)
var state := State.IDLE
var cfg: Dictionary
var grid: Rect2i
var origin: Vector2
var tile_size: float
var land: Array = []
var hit: Array = []
var leaf_taps: Dictionary = {}
var drop_art: Array[Texture2D]
var impact_art: Array[Texture2D]
var rng := RandomNumberGenerator.new()
var exits: Dictionary
var starts: Dictionary
var columns: Dictionary
var side: String
var finish_side: String
var tile: Vector2i
var from_tile: Vector2i
var player
var jump_elapsed := -1.0
var jump_duration := 0.4
var jump_from := Vector2.ZERO
var jump_to := Vector2.ZERO
var cooldown := 0.0
var stun := 0.0
var clock := 0.0
var bob := INF
var wait_drop := 0.0
var wave: Array[Vector2i] = []
var wave_clock := 0.0
var wave_hit := false

func setup(data, overrides: Dictionary) -> bool:
	if data.lotus_cross_defaults.is_empty():
		return false
	cfg = data.bullfrog_defaults.duplicate(true)
	cfg.merge(data.lotus_cross_defaults, true)
	cfg.merge(overrides, true)
	grid = Rect2i(0, 0, maxi(1, int(cfg["grid_cols"])), maxi(1, int(cfg["grid_rows"])))
	tile_size = maxf(8.0, float(cfg["tile_size"]))
	origin = Vector2(cfg["grid_origin_x"], cfg["grid_origin_y"])
	for kind: String in ["a", "b"]:
		var fallback := Vector2i.ZERO if kind == "a" else Vector2i(grid.size.x - 1, 0)
		var preferred := Vector2i(Legacy.vec(cfg["start_" + kind], Vector2(fallback)))
		starts[kind] = preferred if grid.has_point(preferred) else fallback
		exits[kind] = Legacy.vec(cfg["exit_pos_" + kind], center(starts[kind]))
		columns[kind] = clampi(int(cfg["exit_" + kind + "_col"]), 0, grid.size.x - 1)
	for leaf_set: String in cfg["lotus_leaf_sets"]:
		land.append(data.actor_frames(leaf_set, "land", false)["frames"])
		hit.append(data.actor_frames(leaf_set, "hit", false)["frames"])
	drop_art = data.frames_in(str(cfg["waterdrop_fx_dir"]).trim_prefix("assets/"))
	impact_art = data.frames_in(str(cfg["waterdrop_impact_fx_dir"]).trim_prefix("assets/"))
	rng.randomize()
	return true

func center(at: Vector2i) -> Vector2:
	return origin + (Vector2(at) + Vector2(0.5, 0.5)) * tile_size

func tile_at(point: Vector2) -> Vector2i:
	return Vector2i(((point - origin) / tile_size).floor())

func active() -> bool:
	return state != State.IDLE

func time(key: String) -> float:
	return maxf(0.0, float(cfg[key]))

func begin(actor, requested_side: String) -> void:
	player = actor
	side = requested_side.to_lower().strip_edges()
	if side not in ["a", "b"]:
		side = "a" if player.position.distance_squared_to(center(starts["a"])) <= player.position.distance_squared_to(center(starts["b"])) else "b"
	tile = starts[side]
	from_tile = tile
	finish_side = ""
	wait_drop = time("drop_first_delay_sec")
	if player.position.distance_to(center(tile)) <= float(cfg["enter_snap_px"]):
		player.position = center(tile)
		state = State.PLAY
	else:
		state = State.ENTER
		launch(player.position, center(tile), true)

func launch(at: Vector2, dest: Vector2, free_jump: bool) -> void:
	jump_from = at
	jump_to = dest
	jump_elapsed = 0.0
	jump_duration = maxf(0.001, time("player_jump_sec") * (clampf(at.distance_to(dest) / tile_size, 1.0, 2.5) if free_jump else 1.0))
	bob = INF
	if not is_equal_approx(dest.x, at.x):
		player.set_dir("right" if dest.x > at.x else "left")

func move_ready() -> bool:
	return state == State.PLAY and jump_elapsed < 0.0 and cooldown <= 0.0 and stun <= 0.0

func step_to(at: Vector2i) -> bool:
	if not move_ready():
		return false
	var delta := at - tile
	if absi(delta.x) + absi(delta.y) != 1:
		return false
	if not grid.has_point(at):
		return bank("a" if delta.x < 0 else "b") if delta.x != 0 else false
	from_tile = tile
	tile = at
	launch(center(from_tile), center(tile), false)
	return true

func bank(kind: String) -> bool:
	if not move_ready() or tile.x != int(columns[kind]):
		return false
	finish_side = kind
	state = State.EXIT
	launch(center(tile), exits[kind], true)
	wave.clear()
	return true

func pointer(point: Vector2) -> void:
	var dest := tile_at(point)
	if grid.has_point(dest):
		step_to(dest)
		return
	var radius := tile_size * float(cfg["exit_click_radius_ratio"])
	for kind: String in ["a", "b"]:
		if point.distance_to(exits[kind]) <= radius and bank(kind):
			return
	if dest.x < 0:
		bank("a")
	elif dest.x >= grid.size.x:
		bank("b")

func cancel() -> void:
	finish_side = side
	player.position = exits[side]
	state = State.FINISHED

func end() -> void:
	player.ground_jump = 0.0
	player.refresh_height()
	player.select_animation("idle")
	player = null
	state = State.IDLE
	wave.clear()
	jump_elapsed = -1.0
	cooldown = 0.0
	stun = 0.0
	bob = INF

func occupied() -> Vector2i:
	return from_tile if jump_elapsed >= 0.0 and jump_elapsed < jump_duration * clampf(float(cfg["jump_hit_origin_frac"]), 0.0, 1.0) else tile

func spawn_wave() -> void:
	var candidates: Array[Vector2i] = []
	for y in grid.size.y:
		for x in grid.size.x:
			var at := Vector2i(x, y)
			if not bool(cfg["drop_exclude_player_tile"]) or at != occupied():
				candidates.append(at)
	if candidates.is_empty():
		candidates.append(tile)
	while wave.size() < maxi(1, int(cfg["drops_per_wave"])) and not candidates.is_empty():
		wave.append(candidates.pop_at(rng.randi_range(0, candidates.size() - 1)))
	wave_clock = 0.0
	wave_hit = false

func warning_time() -> float:
	return maxf(0.25, time("drop_shadow_sec"))

func tick_wave(dt: float) -> void:
	if not bool(cfg["drops_enabled"]) or state != State.PLAY:
		return
	if wave.is_empty():
		if stun > 0.0:
			return
		wait_drop -= dt
		if wait_drop <= 0.0:
			spawn_wave()
		return
	wave_clock += dt
	var impact := warning_time() + time("drop_fall_sec")
	if not wave_hit and wave_clock >= impact:
		wave_hit = true
		sound_requested.emit("splash" if occupied() in wave and stun <= 0.0 else "water_drop")
		for at in wave:
			leaf_taps[at] = clock
		if occupied() in wave and stun <= 0.0:
			tile = occupied()
			from_tile = tile
			jump_elapsed = -1.0
			bob = INF
			player.position = center(tile)
			player.ground_jump = 0.0
			stun = time("falldown_sec")
	if wave_clock >= impact + time("drop_impact_sec"):
		wave.clear()
		wait_drop = maxf(0.5, time("drop_interval_sec"))

func tick(dt: float) -> void:
	clock += dt
	queue_redraw()
	if state == State.IDLE or state == State.FINISHED:
		return
	bob += dt
	stun = maxf(0.0, stun - dt)
	cooldown = maxf(0.0, cooldown - dt)
	if jump_elapsed >= 0.0:
		jump_elapsed += dt
		var t := clampf(jump_elapsed / jump_duration, 0.0, 1.0)
		player.position = jump_from.lerp(jump_to, t)
		player.ground_jump = sin(t * PI) * time("player_jump_height")
		if t >= 1.0:
			jump_elapsed = -1.0
			cooldown = time("player_land_cooldown_sec")
			player.ground_jump = 0.0
			if state == State.EXIT:
				state = State.FINISHED
				return
			state = State.PLAY
			sound_requested.emit("water_drop")
			leaf_taps[tile] = clock
			bob = 0.0
	elif state == State.PLAY and is_finite(bob):
		var offsets: Array = cfg["player_land_bob_y"]
		var index := int(bob * time("anim_fps"))
		player.position = center(tile) + Vector2(0, float(offsets[index]) if index < offsets.size() else 0)
		if index >= offsets.size():
			bob = INF
	tick_wave(dt)
	player.refresh_height()
	var anim := "falldown" if stun > 0.0 else "jump" if jump_elapsed >= 0.0 else "idle"
	player.select_animation(anim)
	if not player.frames.is_empty():
		var frame := floori(clock * time("anim_fps"))
		if anim == "falldown":
			var ratio: float = 0.25
			var spans: Array = cfg["falldown_frame_sec"]
			if spans.size() >= 2 and float(spans[0]) + float(spans[1]) > 0:
				ratio = float(spans[0]) / (float(spans[0]) + float(spans[1]))
			frame = 0 if stun > time("falldown_sec") * (1.0 - ratio) else player.frames.size() - 1
		player.draw_frame(frame)

func _paint(frames: Array, at: Vector2, t: float, fps: float, loop: bool, fit_tile := false) -> void:
	if frames.is_empty():
		return
	var index := maxi(0, int(t * fps))
	var tex: Texture2D = frames[index % frames.size() if loop else mini(index, frames.size() - 1)]
	var dim := Vector2.ONE * tile_size if fit_tile else tex.get_size()
	draw_texture_rect(tex, Rect2((at - dim * 0.5).round(), dim), false)

func _draw() -> void:
	if cfg.is_empty():
		return
	var fps := maxf(0.001, time("anim_fps"))
	for y in grid.size.y:
		for x in grid.size.x:
			var at := Vector2i(x, y)
			if land.is_empty():
				draw_circle(center(at), tile_size * 0.44, Color("#67a53f"))
				continue
			var variant := (x + y * grid.size.x) % land.size()
			var age := clock - float(leaf_taps.get(at, -1000.0))
			var hit_time: float = time("leaf_hit_sec") if time("leaf_hit_sec") > 0 else hit[variant].size() / fps
			if age < hit_time:
				_paint(hit[variant], center(at), age, fps, false, true)
			else:
				_paint(land[variant], center(at), clock, fps, true, true)
	var shadow := warning_time()
	var impact := shadow + time("drop_fall_sec")
	for at in wave:
		var pos := center(at)
		if wave_clock < shadow:
			var fade := maxf(0.001, minf(time("shadow_fade_sec"), shadow * 0.45))
			var alpha := clampf(minf(wave_clock, shadow - wave_clock) / fade, 0.0, 1.0)
			draw_circle(pos, tile_size * 0.31, Color(0.1, 0.14, 0.30, alpha * 0.7))
		elif wave_clock < impact:
			var t := (wave_clock - shadow) / maxf(0.001, time("drop_fall_sec"))
			_paint(drop_art, pos - Vector2(0, time("drop_start_height") * (1.0 - t)), wave_clock - shadow, time("drop_anim_fps"), false)
		else:
			_paint(impact_art, pos, wave_clock - impact, time("drop_anim_fps"), false)

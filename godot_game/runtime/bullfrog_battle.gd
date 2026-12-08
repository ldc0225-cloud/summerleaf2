extends RefCounted
## Deterministic battle model. Presentation and field persistence consume this state.
const Arena := preload("res://runtime/bullfrog_arena.gd")
enum Phase { HOLD, PAN, ENTER, TITLE, WAIT, BOSS_JUMP, SPLASH, RISE, WAVES,
	HIT, ALLY_DELAY, ALLY_READY, COUNTER, PREP, ASCENT, TICKLE, RETURN,
	SINK, SUBMERGED, MISS, WIN, LOSE, DONE }

var arena: Arena
var rng := RandomNumberGenerator.new()
var phase: Phase
var elapsed := 0.0
var duration := 0.0
var tile := Arena.INVALID_TILE
var origin_tile := Arena.INVALID_TILE
var ally := Arena.INVALID_TILE
var jump_time := -1.0
var cooldown := 0.0
var hurt_remaining := 0.0
var lives: int
var dodges := 0
var sets_cleared := 0
var waves: Array[Dictionary] = []
var settled := 0
var hit_this_turn := false
var penalty := false
var after_counter := false
var result := 0

func start(field: Arena, seed_value: int = -1) -> void:
	arena = field
	if seed_value == -1:
		rng.randomize()
	else:
		rng.seed = seed_value
	tile = arena.start
	origin_tile = tile
	lives = maxi(1, int(arena.config["player_lives"]))
	enter(Phase.HOLD, sec("intro_cam_hold_sec"))

func sec(key: String) -> float:
	return maxf(0.0, float(arena.config[key]))

func enter(next: Phase, length: float) -> void:
	phase = next
	elapsed = 0.0
	duration = maxf(0.0, length)

func moving_allowed() -> bool:
	return phase in [Phase.TITLE, Phase.WAIT, Phase.BOSS_JUMP, Phase.SPLASH, Phase.WAVES,
		Phase.ALLY_DELAY, Phase.ALLY_READY, Phase.COUNTER, Phase.MISS] 		and jump_time < 0.0 and cooldown <= 0.0 and hurt_remaining <= 0.0

func jump(to: Vector2i) -> bool:
	if not moving_allowed() or not arena.can_jump(tile, to):
		return false
	origin_tile = tile
	tile = to
	jump_time = 0.0
	return true

func jump_fraction() -> float:
	return clampf(jump_time / maxf(0.001, sec("player_jump_sec")), 0.0, 1.0)

func update_motion(dt: float) -> void:
	hurt_remaining = maxf(0.0, hurt_remaining - dt)
	cooldown = maxf(0.0, cooldown - dt)
	if jump_time < 0.0:
		return
	jump_time += dt
	if jump_time + 0.000001 >= sec("player_jump_sec"):
		jump_time = -1.0
		cooldown = sec("player_land_cooldown_sec")

func begin_splash(all_tiles: bool) -> void:
	penalty = all_tiles
	ally = Arena.INVALID_TILE
	after_counter = false
	enter(Phase.SPLASH, sec("splash_fade_in_sec") + sec("splash_fade_hold_sec") + sec("splash_fade_out_sec"))

func begin_waves() -> void:
	waves = arena.waves(sets_cleared, rng, penalty)
	settled = 0
	hit_this_turn = false
	enter(Phase.WAVES, float(waves[-1].end_at) if not waves.is_empty() else 0.0)

func advance_waves() -> void:
	while settled < waves.size() and elapsed >= float(waves[settled].impact_at):
		var danger: Array = waves[settled].danger
		settled += 1
		var occupied := tile if jump_time < 0.0 else arena.occupancy(origin_tile, tile, jump_time)
		if not hit_this_turn and occupied in danger:
			hit_this_turn = true
			lives -= 1
			tile = occupied
			origin_tile = occupied
			jump_time = -1.0
			hurt_remaining = sec("falldown_sec")
	if elapsed < duration:
		return
	waves.clear()
	if penalty:
		dodges = 0
	elif not hit_this_turn:
		dodges += 1
	if hit_this_turn and hurt_remaining > 0.0:
		enter(Phase.HIT, hurt_remaining)
	else:
		after_hit()

func after_hit() -> void:
	if lives <= 0:
		result = 2
		enter(Phase.LOSE, sec("result_hold_sec"))
	else:
		enter(Phase.WAIT, sec("attack_interval_sec"))

func choose_ally() -> Vector2i:
	var candidates: Array[Vector2i] = []
	var far: Array[Vector2i] = []
	for leaf in arena.leaves:
		if leaf != tile:
			candidates.append(leaf)
			var d := leaf - tile
			if absi(d.x) + absi(d.y) >= 8:
				far.append(leaf)
	var pool := far if not far.is_empty() else candidates
	return pool[rng.randi_range(0, pool.size() - 1)] if not pool.is_empty() else tile

func tick(dt: float) -> void:
	if phase == Phase.DONE:
		return
	update_motion(dt)
	elapsed += dt
	if phase == Phase.WAVES:
		advance_waves()
		return
	if phase == Phase.COUNTER and tile == ally and jump_time < 0.0:
		enter(Phase.PREP, sec("counter_prep_sec"))
		return
	if elapsed < duration:
		return
	match phase:
		Phase.HOLD:
			enter(Phase.PAN, sec("intro_cam_pan_sec"))
		Phase.PAN:
			enter(Phase.ENTER, sec("intro_enter_sec"))
		Phase.ENTER:
			enter(Phase.TITLE, sec("intro_title_sec"))
		Phase.TITLE:
			enter(Phase.WAIT, sec("intro_cooldown_sec"))
		Phase.WAIT:
			if not arena.config["combat_enabled"]:
				return
			if dodges >= maxi(1, int(arena.config["dodges_before_counter"])):
				enter(Phase.ALLY_DELAY, sec("counter_spawn_delay_sec"))
			else:
				enter(Phase.BOSS_JUMP, sec("boss_jump1_sec") + sec("boss_jump2_sec") + sec("boss_jump3_sec"))
		Phase.BOSS_JUMP:
			begin_splash(false)
		Phase.SPLASH:
			enter(Phase.RISE, sec("rise_sec"))
		Phase.RISE:
			if after_counter:
				enter(Phase.WAIT, sec("attack_interval_sec"))
			else:
				begin_waves()
		Phase.HIT:
			after_hit()
		Phase.ALLY_DELAY:
			ally = choose_ally()
			enter(Phase.ALLY_READY, sec("counter_ready_delay_sec"))
		Phase.ALLY_READY:
			enter(Phase.COUNTER, sec("counter_window_sec"))
		Phase.COUNTER:
			enter(Phase.MISS, sec("boss_jump3_sec"))
		Phase.MISS:
			begin_splash(true)
		Phase.PREP:
			enter(Phase.ASCENT, sec("counter_ascent_sec"))
		Phase.ASCENT:
			enter(Phase.TICKLE, sec("tickle_sec"))
		Phase.TICKLE:
			enter(Phase.RETURN, sec("counter_return_sec"))
		Phase.RETURN:
			ally = Arena.INVALID_TILE
			enter(Phase.SINK, sec("sink_sec"))
		Phase.SINK:
			enter(Phase.SUBMERGED, sec("submerged_sec"))
		Phase.SUBMERGED:
			sets_cleared += 1
			dodges = 0
			after_counter = true
			if sets_cleared >= maxi(1, int(arena.config["sets_to_win"])):
				result = 1
				enter(Phase.WIN, sec("result_hold_sec"))
			else:
				enter(Phase.RISE, sec("rise_sec"))
		Phase.WIN, Phase.LOSE:
			enter(Phase.DONE, 0.0)

func cancel() -> void:
	enter(Phase.DONE, 0.0)

extends Node2D
const Arena := preload("res://runtime/bullfrog_arena.gd")
const Legacy := preload("res://runtime/legacy_data.gd")
const Battle := preload("res://runtime/bullfrog_battle.gd")
const P := Battle.Phase

var battle := Battle.new()
var land: Array = []
var disturbed: Array = []
var variants: Dictionary = {}
var leaf_hits: Dictionary = {}
var boss_art: Dictionary = {}
var ally_art: Array[Texture2D]
var drop_art: Array[Texture2D]
var impact_art: Array[Texture2D]
var splash_art: Array[Texture2D]
var game
var clock := 0.0
var return_map: String
var return_pos: Vector2
var source_event: String

func setup(host, arena: Arena, params: Dictionary) -> void:
	game = host
	source_event = game.vm.top_id
	return_map = str(params.get("return_map", arena.exit_map))
	return_pos = Legacy.vec(params.get("return_pos"), arena.exit_pos)
	battle.start(arena)
	var art_rng := RandomNumberGenerator.new()
	art_rng.randomize()
	for leaf_set: String in arena.config["lotus_leaf_sets"]:
		land.append(game.data.actor_frames(leaf_set, "land", false).frames)
		disturbed.append(game.data.actor_frames(leaf_set, "hit", false).frames)
	for tile in arena.leaves:
		variants[tile] = art_rng.randi_range(0, maxi(0, land.size() - 1))
	for anim: String in ["idle", "jump1", "jump2", "jump3", "jumpfly", "down", "sink", "emerge"]:
		boss_art[anim] = game.data.actor_frames(str(arena.config["bullfrog_char"]), anim, false).frames
	ally_art = game.data.actor_frames(str(arena.config["ally_frog_char"]), "idle", false).frames
	drop_art = _effects("waterdrop_fx_dir")
	impact_art = _effects("waterdrop_impact_fx_dir")
	splash_art = _effects("splash_attack_fx_dir")
	game.camera_target = ""
	game.camera_damping = 0.0
	game.camera_fixed = arena.intro_center
	game.set_zoom({"val": arena.config["arena_world_zoom"], "duration_sec": 0.0})
	game.player.hide()

func _effects(key: String) -> Array[Texture2D]:
	return game.data.frames_in(str(battle.arena.config[key]).trim_prefix("assets/"))

func tick(dt: float) -> void:
	clock += dt
	for tile: Vector2i in leaf_hits.keys():
		if clock - float(leaf_hits[tile]) > 2.0:
			leaf_hits.erase(tile)
	var old_phase := battle.phase
	var old_settled := battle.settled
	var old_waves := battle.waves.duplicate()
	var was_jumping := battle.jump_time >= 0.0
	battle.tick(dt)
	if old_phase == P.WAVES:
		for index in range(old_settled, battle.settled):
			for tile: Vector2i in old_waves[index].danger:
				leaf_hits[tile] = clock
	if (was_jumping and battle.jump_time < 0.0) or (old_phase == P.ENTER and battle.phase == P.TITLE):
		leaf_hits[battle.tile] = clock
	_present_player()
	queue_redraw()

func _present_player() -> void:
	var tile := battle.tile
	var arena := battle.arena
	var phase := battle.phase
	var t := clampf(battle.elapsed / maxf(battle.duration, 0.001), 0.0, 1.0)
	var at := arena.center(tile)
	var height := 0.0
	var anim := "idle"
	game.camera_fixed = arena.intro_center if phase == P.HOLD else arena.camera_center
	if phase == P.PAN:
		game.camera_fixed = arena.intro_center.lerp(arena.camera_center, smoothstep(0.0, 1.0, t))
	# Keep the original phase timing; affine projection doesn't yet match Pygame's per-position tilt.
	game.player.visible = phase not in [P.HOLD, P.PAN, P.DONE]
	if phase == P.ENTER:
		at += Vector2(0, arena.tile_size * 1.5 * (1.0 - t))
		height = sin(t * PI) * battle.sec("player_jump_height")
		anim = "jump"
	elif battle.jump_time >= 0.0:
		var f := battle.jump_fraction()
		at = arena.center(battle.origin_tile).lerp(at, f)
		height = sin(f * PI) * battle.sec("player_jump_height")
		anim = "jump"
	elif phase in [P.ASCENT, P.TICKLE, P.RETURN]:
		var belly := _boss_foot() - Vector2(0, arena.tile_size)
		var peak := battle.sec("boss_jumpfly_height") - battle.sec("tickle_belly_height_below")
		var f := t if phase == P.ASCENT else 1.0 - t if phase == P.RETURN else 1.0
		at = at.lerp(belly, f)
		height = peak * f + (sin(f * PI) * 20.0)
		anim = "tickle" if phase == P.TICKLE else "jump"
	elif battle.hurt_remaining > 0.0:
		anim = "falldown"
	game.player.position = at
	game.player.ground_jump = height
	game.player.refresh_height()
	game.player.z_index = 7 if phase in [P.ASCENT, P.TICKLE, P.RETURN] else 0
	game.player.select_animation(anim)
	if not game.player.frames.is_empty():
		var idx := floori(clock * battle.sec("anim_fps"))
		if anim == "falldown":
			idx = 0 if battle.sec("falldown_sec") - battle.hurt_remaining < battle.sec("falldown_sec") * 0.25 else game.player.frames.size() - 1
		game.player.draw_frame(idx)

func jump_to(tile: Vector2i) -> void:
	var from := battle.tile
	if battle.jump(tile) and tile.x != from.x:
		game.player.set_dir("right" if tile.x > from.x else "left")

func _boss_foot() -> Vector2:
	var a := battle.arena
	return a.origin + Vector2(float(a.boss.position.x) + a.boss.size.x * 0.5, a.boss.end.y) * a.tile_size

func painted(frames: Array, at: Vector2, t: float, fps: float, loop: bool, foot := false) -> bool:
	if frames.is_empty():
		return false
	var i := maxi(0, int(t * fps))
	var image: Texture2D = frames[i % frames.size() if loop else mini(i, frames.size() - 1)]
	var size := image.get_size()
	draw_texture(image, (at - size * Vector2(0.5, 1.0 if foot else 0.5)).round())
	return true

func _draw() -> void:
	if battle.arena == null or battle.phase == P.DONE:
		return
	var a := battle.arena
	var phase := battle.phase
	var t := battle.elapsed
	var fps := battle.sec("anim_fps")
	for tile in a.leaves:
		var at := a.center(tile)
		var since := clock - float(leaf_hits.get(tile, -1000.0))
		var drawn := false
		if not land.is_empty():
			var variant: int = variants[tile]
			var hits: Array = disturbed[variant]
			drawn = painted(hits, at, since, fps, false) if since < hits.size() / maxf(fps, 1.0) else false
			if not drawn:
				drawn = painted(land[variant], at, clock, fps, true)
		if not drawn:
			draw_circle(at, a.tile_size * 0.44, Color("#66a93f"))
	for wave in battle.waves:
		if t < float(wave.shadow_at) or t >= float(wave.end_at):
			continue
		for tile: Vector2i in wave.danger:
			var at := a.center(tile)
			if t < float(wave.impact_at):
				var alpha := minf(1.0, (t - float(wave.shadow_at)) / maxf(0.001, battle.sec("shadow_fade_sec")))
				draw_circle(at, a.tile_size * 0.30, Color(0.14, 0.13, 0.36, alpha * 0.64))
			if t >= float(wave.impact_at):
				painted(impact_art, at, t - float(wave.impact_at), battle.sec("drop_anim_fps"), false)
			elif t >= float(wave.drop_at):
				var f := clampf((t - float(wave.drop_at)) / maxf(0.001, battle.sec("drop_fall_sec")), 0.0, 1.0)
				var drop_at := at - Vector2(0, battle.sec("drop_start_height") * (1.0 - f))
				if not painted(drop_art, drop_at, t - float(wave.drop_at), battle.sec("drop_anim_fps"), false):
					draw_circle(drop_at, 4.0, Color.SKY_BLUE)
	if battle.ally != Arena.INVALID_TILE:
		var at := a.center(battle.ally)
		draw_arc(at, a.tile_size * 0.43, 0.0, TAU, 18, Color("#fce981"), 1.5, true)
		painted(ally_art, at, clock, fps, true, true)
	var state := "idle"
	var offset := 0.0
	var j1 := maxf(0.001, battle.sec("boss_jump1_sec"))
	var j2 := battle.sec("boss_jump2_sec")
	var j3 := maxf(0.001, battle.sec("boss_jump3_sec"))
	var peak := battle.sec("boss_jumpfly_height")
	match phase:
		P.BOSS_JUMP:
			state = "jump1" if t < j1 else "jump2" if t < j1 + j2 else "jump3"
			offset = (sin(t / j1 * PI * 0.5) if t < j1 else 1.0 if t < j1 + j2 else cos(clampf((t - j1 - j2) / j3, 0, 1) * PI * 0.5)) * battle.sec("boss_jump_height")
		P.COUNTER, P.PREP, P.ASCENT:
			state = "jump1" if phase == P.COUNTER and t < j1 else "jumpfly"
			offset = peak * (sin(t / j1 * PI * 0.5) if state == "jump1" else 1.0)
		P.TICKLE, P.RETURN, P.WIN:
			state = "down"
			offset = peak if phase == P.TICKLE else peak * (1.0 - clampf(t / maxf(0.001, battle.sec("boss_counter_descend_sec")), 0, 1)) if phase == P.RETURN else 0.0
		P.MISS:
			state = "jump3"
			offset = peak * cos(clampf(t / j3, 0, 1) * PI * 0.5)
		P.SINK:
			state = "sink"
		P.RISE:
			state = "emerge"
	var foot := _boss_foot()
	if phase == P.SPLASH or phase == P.SINK:
		painted(splash_art, foot - Vector2(0, 28), t, battle.sec("splash_fx_fps"), false, true)
	if phase not in [P.SPLASH, P.SUBMERGED]:
		painted(boss_art[state], foot - Vector2(0, offset), clock if state == "idle" else t, fps, state in ["idle", "jumpfly"], true)

func caption() -> String:
	match battle.phase:
		P.HOLD, P.PAN, P.ENTER:
			return ""
		P.TITLE:
			return str(battle.arena.config["intro_title_text"])
		P.ALLY_READY:
			return "도와주는 개구리가 있는 연꽃잎으로!"
		P.COUNTER:
			return "지금! 개구리 위로 뛰어!"
		P.PREP, P.ASCENT, P.TICKLE:
			return "간질간질!"
		P.MISS:
			return "반격 실패!"
		P.WIN:
			return "승리!"
		P.LOSE:
			return "다시 도전해 보자"
		P.WAVES:
			return "그림자를 피해 연꽃잎으로!"
	return "목숨 %d  ·  세트 %d  ·  회피 %d" % [battle.lives, battle.sets_cleared + 1, battle.dodges]

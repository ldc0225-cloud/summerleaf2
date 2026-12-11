extends Node2D
const Arena := preload("res://runtime/bullfrog_arena.gd")
const Legacy := preload("res://runtime/legacy_data.gd")
const FieldArt := preload("res://runtime/field_art.gd")
const Battle := preload("res://runtime/bullfrog_battle.gd")
const P := Battle.Phase

var battle := Battle.new()
var land: Array = []
var disturbed: Array = []
var variants: Dictionary = {}
var leaf_hits: Dictionary = {}
var boss_art: Dictionary = {}
var boss_sprite := Sprite2D.new()
var ally_art: Array[Texture2D]
var drop_art: Array[Texture2D]
var impact_art: Array[Texture2D]
var splash_art: Array[Texture2D]
var counter_splash_art: Array[Texture2D]
var wave_art: Array[Texture2D]
var splashes: Array[Dictionary] = []
var splash_screen: ColorRect
var field_player: Node2D
var counter_zoom := false
var tilted := false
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
	boss_sprite.centered = false
	boss_sprite.hide()
	add_child(boss_sprite)
	ally_art = game.data.actor_frames(str(arena.config["ally_frog_char"]), "idle", false).frames
	drop_art = _effects("waterdrop_fx_dir")
	impact_art = _effects("waterdrop_impact_fx_dir")
	splash_art = _effects("splash_attack_fx_dir")
	counter_splash_art = _effects("splash_counter_fx_dir")
	wave_art = _effects("wave_fx_dir")
	splash_screen = ColorRect.new()
	splash_screen.size = game.ui.size
	splash_screen.color = Color.TRANSPARENT
	splash_screen.mouse_filter = Control.MOUSE_FILTER_IGNORE
	splash_screen.z_index = 11
	game.ui.add_child(splash_screen)
	splash_screen.hide()
	visibility_changed.connect(func() -> void:
		if not visible and is_instance_valid(splash_screen):
			splash_screen.hide()
		if is_instance_valid(field_player):
			field_player.set_activity_shadow_hidden(visible)
	)
	game.camera_target = ""
	game.camera_damping = 0.0
	game.camera_fixed = arena.intro_center
	if arena.config.get("world_zoom_auto", true):
		game.set_zoom({"val": arena.config["arena_world_zoom"], "duration_sec": 0.0})
	game.player.hide()
	field_player = game.player
	field_player.set_activity_shadow_hidden(visible)
	_present_boss()

func _exit_tree() -> void:
	if is_instance_valid(field_player):
		field_player.set_activity_shadow_hidden(false)
	if is_instance_valid(splash_screen):
		splash_screen.queue_free()

func _effects(key: String) -> Array[Texture2D]:
	return game.data.frames_in(str(battle.arena.config[key]).trim_prefix("assets/"))

func tick(dt: float) -> void:
	clock += dt
	for tile: Vector2i in leaf_hits.keys():
		if clock - float(leaf_hits[tile]) > maxf(2.0, wave_art.size() / maxf(1.0, battle.sec("anim_fps"))):
			leaf_hits.erase(tile)
	for i in range(splashes.size() - 1, -1, -1):
		if clock - float(splashes[i]["start"]) >= float(splashes[i]["span"]):
			splashes.remove_at(i)
	var old_phase := battle.phase
	var old_lives := battle.lives
	var old_settled := battle.settled
	var old_waves := battle.waves.duplicate()
	var was_jumping := battle.jump_time >= 0.0
	battle.tick(dt)
	if old_phase != battle.phase:
		if battle.phase == P.SPLASH:
			_spawn_splash(false)
		elif battle.phase == P.SINK:
			_spawn_splash(true)
		elif battle.phase == P.TICKLE:
			game.play_sfx("item_pickup")
		elif battle.phase == P.WIN:
			game.play_sfx("game_finish")
		elif battle.phase == P.LOSE:
			game.play_sfx("game_try_again")
	if old_lives > battle.lives:
		game.play_sfx("bump")
	if old_phase == P.WAVES:
		if battle.settled > old_settled and old_lives == battle.lives:
			game.play_sfx("water_drop")
		for index in range(old_settled, battle.settled):
			for tile: Vector2i in old_waves[index].danger:
				leaf_hits[tile] = clock
	if (was_jumping and battle.jump_time < 0.0) or (old_phase == P.ENTER and battle.phase == P.TITLE):
		leaf_hits[battle.tile] = clock
	_present_camera()
	_present_splash_fade()
	_present_player()
	queue_redraw()

func _present_camera() -> void:
	var phase := battle.phase
	var arena := battle.arena
	var should_tilt := phase in [P.BOSS_JUMP, P.COUNTER, P.PREP, P.ASCENT, P.TICKLE, P.RETURN, P.MISS]
	if should_tilt != tilted:
		tilted = should_tilt
		game.tilt_goal = clampf(battle.sec("boss_jump_tilt_factor"), 0.25, 1.0) if tilted else 1.0
		game.effect_seconds = battle.sec("boss_tilt_in_sec" if tilted else "boss_tilt_out_sec")
	var prep := phase == P.PREP
	if prep != counter_zoom:
		counter_zoom = prep
		game.camera_damping = battle.sec("counter_zoom_cam_dur_sec")
		if arena.config.get("world_zoom_auto", true):
			var zoom := battle.sec("counter_zoom_value" if prep else "arena_world_zoom")
			var duration := battle.sec("counter_zoom_in_sec" if prep else "counter_zoom_restore_sec")
			game.set_zoom({"val": zoom, "duration_sec": duration})
	game.camera_fixed = arena.center(battle.tile) if prep else arena.camera_center
	if phase == P.HOLD:
		game.camera_fixed = arena.intro_center
	elif phase == P.PAN:
		var t := battle.elapsed / maxf(0.001, battle.duration)
		game.camera_fixed = arena.intro_center.lerp(arena.camera_center, smoothstep(0.0, 1.0, t))

func _spawn_splash(counter: bool) -> void:
	game.play_sfx("splash")
	var frames := counter_splash_art if counter and not counter_splash_art.is_empty() else splash_art
	if frames.is_empty():
		frames = wave_art
	if frames.is_empty():
		return
	var fps := maxf(1.0, battle.sec("splash_fx_fps"))
	var offset := float(battle.arena.config["splash_counter_offset_y" if counter else "splash_attack_offset_y"])
	splashes.append({"start": clock, "span": maxf(0.15, frames.size() / fps),
		"frames": frames, "fps": fps, "at": _boss_foot() + Vector2(0, offset)})

func _present_splash_fade() -> void:
	if battle.phase != P.SPLASH:
		splash_screen.hide()
		return
	var fade_in := maxf(0.05, battle.sec("splash_fade_in_sec"))
	var hold := battle.sec("splash_fade_hold_sec")
	var fade_out := maxf(0.05, battle.sec("splash_fade_out_sec"))
	var t := battle.elapsed
	var weight := minf(clampf(t / fade_in, 0.0, 1.0), clampf(1.0 - (t - fade_in - hold) / fade_out, 0.0, 1.0))
	var rgb: Array = battle.arena.config["splash_fade_color"]
	if rgb.size() < 3:
		rgb = [160, 210, 255]
	splash_screen.color = Color8(int(rgb[0]), int(rgb[1]), int(rgb[2]), roundi(clampf(battle.sec("splash_fade_alpha_max"), 0.0, 255.0) * weight))
	splash_screen.visible = is_visible_in_tree() and splash_screen.color.a > 0.0

func _present_player() -> void:
	var tile := battle.tile
	var arena := battle.arena
	var phase := battle.phase
	var t := clampf(battle.elapsed / maxf(battle.duration, 0.001), 0.0, 1.0)
	var at := arena.center(tile)
	var height := 0.0
	var anim := "idle"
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

func painted(frames: Array, at: Vector2, t: float, fps: float, loop: bool,
		foot := false, height := 0.0, draw_size := Vector2.ZERO) -> bool:
	if frames.is_empty():
		return false
	var i := maxi(0, int(t * fps))
	var image: Texture2D = frames[i % frames.size() if loop else mini(i, frames.size() - 1)]
	var size := draw_size if draw_size != Vector2.ZERO else image.get_size()
	if foot or height > 0.0:
		var upright := _upright_y()
		draw_set_transform_matrix(Transform2D(Vector2.RIGHT, upright, at - upright * height))
		draw_texture_rect(image, Rect2((-size * Vector2(0.5, 1.0 if foot else 0.5)).round(), size), false)
		draw_set_transform_matrix(Transform2D.IDENTITY)
	else:
		draw_texture_rect(image, Rect2((at - size * 0.5).round(), size), false)
	return true

func _upright_y() -> Vector2:
	var basis: Transform2D = game.world.transform
	var scale := maxf(0.01, basis.x.x)
	return Vector2(-basis.y.x, scale) / maxf(0.01, basis.y.y)

func _warning_alpha(wave: Dictionary, t: float) -> float:
	var begin := float(wave.shadow_at)
	var end := float(wave.drop_at)
	if t < begin or t >= end:
		return 0.0
	var fade := minf(battle.sec("shadow_fade_sec"), (end - begin) * 0.45)
	var weight := clampf(minf(t - begin, end - t) / fade, 0.0, 1.0) if fade > 0.001 else 1.0
	return (80.0 + floorf(40.0 * absf(sin(t * 8.0)))) / 255.0 * weight

func _ellipse(at: Vector2, size: Vector2, color: Color, filled: bool) -> void:
	var upright := _upright_y()
	var radii := size * 0.5
	var points := PackedVector2Array()
	for i in 25:
		var v := Vector2.from_angle(TAU * float(i) / 24.0) * radii
		points.append(at + Vector2(v.x, 0) + upright * (v.y + radii.y * 0.6))
	if filled:
		points.remove_at(points.size() - 1)
		draw_colored_polygon(points, color)
	else:
		draw_polyline(points, color, 1.5, true)

func _draw() -> void:
	if battle.arena == null or battle.phase == P.DONE:
		return
	var a := battle.arena
	var phase := battle.phase
	var t := battle.elapsed
	var fps := battle.sec("anim_fps")
	var ripple_duration := wave_art.size() / maxf(1.0, fps)
	for tile: Vector2i in leaf_hits:
		var age := clock - float(leaf_hits[tile])
		if age < ripple_duration:
			painted(wave_art, a.center(tile), age, fps, false)
	for burst in splashes:
		painted(burst["frames"], burst["at"], clock - burst["start"], burst["fps"], false)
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
	var shadows := {}
	for wave in battle.waves:
		var alpha := _warning_alpha(wave, t)
		if alpha > 0.0:
			for tile: Vector2i in wave.danger:
				shadows[tile] = maxf(float(shadows.get(tile, 0.0)), alpha)
	for tile: Vector2i in shadows:
		_ellipse(a.center(tile), Vector2(0.7, 0.35) * a.tile_size, Color(20.0 / 255.0, 30.0 / 255.0, 60.0 / 255.0, shadows[tile]), true)
	for wave in battle.waves:
		if t < float(wave.shadow_at) or t >= float(wave.end_at):
			continue
		for tile: Vector2i in wave.danger:
			var at := a.center(tile)
			if t >= float(wave.impact_at):
				painted(impact_art, at, t - float(wave.impact_at), battle.sec("drop_anim_fps"), false)
			elif t >= float(wave.drop_at):
				var f := clampf((t - float(wave.drop_at)) / maxf(0.001, battle.sec("drop_fall_sec")), 0.0, 1.0)
				var height := battle.sec("drop_start_height") * (1.0 - f)
				if not painted(drop_art, at, t - float(wave.drop_at), battle.sec("drop_anim_fps"), false, false, height):
					draw_circle(at - _upright_y() * height, 4.0, Color.SKY_BLUE)
	if battle.ally != Arena.INVALID_TILE:
		var at := a.center(battle.ally)
		if phase in [P.ALLY_READY, P.COUNTER]:
			_ellipse(at, Vector2(1.0, 0.5) * a.tile_size, Color8(255, 230, 80, 140), false)
		painted(ally_art, at, clock, fps, true, true)
	# Refresh after the camera projection, so attack art aligns in the current view.
func present_projection() -> void:
	_present_boss()

func _present_boss() -> void:
	var phase := battle.phase
	if phase in [P.SPLASH, P.SUBMERGED, P.DONE]:
		boss_sprite.hide()
		return
	var t := battle.elapsed
	var fps := battle.sec("anim_fps")
	var a := battle.arena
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
	var frames: Array = boss_art[state]
	if frames.is_empty():
		boss_sprite.hide()
		return
	var frame := maxi(0, int((clock if state == "idle" else t) * fps))
	boss_sprite.texture = frames[frame % frames.size() if state in ["idle", "jumpfly"] else mini(frame, frames.size() - 1)]
	var size := Vector2(a.boss.size) * a.tile_size
	var ratio := size / boss_sprite.texture.get_size()
	var upright := _upright_y()
	var anchor := (-size * Vector2(0.5, 1.0)).round()
	boss_sprite.transform = Transform2D(Vector2.RIGHT * ratio.x, upright * ratio.y,
		_boss_foot() + Vector2(anchor.x, 0.0) + upright * (anchor.y - offset))
	# Leave the pond surface, leaves and splash at their usual depth. Only
	# lift the boss over foreground flowers during its attacking leap.
	var airborne_attack := phase == P.BOSS_JUMP and offset > 0.01
	boss_sprite.z_as_relative = not airborne_attack
	boss_sprite.z_index = FieldArt.FOREGROUND_FX_Z if airborne_attack else 0
	boss_sprite.show()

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

extends Node2D
const Actor := preload("res://runtime/actor.gd")
const FieldArt := preload("res://runtime/field_art.gd")
const Rules := preload("res://runtime/baseball_rules.gd")
const S := Rules.Swing
enum State { MENU, INTRO, TURN_FADE, AIM, POWER, CONFIRM, PAUSE, SWING, ARC, BOUNCE, ROLL, CATCH, RESULT, RECORD, MATCH_END, NPC_SUMMARY, DEMO_END }
var state := State.MENU
var rules: Rules
var game
var rng := RandomNumberGenerator.new()
var font: Font
var ball: Texture2D
var bat_idle: Array[Texture2D]
var bat_swing: Array[Texture2D]
var batter_art: Dictionary = {}
var waiting_art: Dictionary = {}
var player_visual_was_visible := true
var angle := 0.0
var marker := 0.5
var locked_dir := 0.0
var plan: Dictionary = {}
var elapsed := 0.0
var phase := 0.0
var ball_at: Vector2
var ball_h := 0.0
var power_shake_left := 0.0
var previous_shake: Dictionary = {}
var bounce_dist := 0.0
var roll_dist := 0.0
var roll_done := 0.0
var bounce_count := 0
var bounce_sec := 0.3
var ground_from: Vector2
var ground_dir: Vector2
var first_landing: Vector2
var landing_result: Dictionary = {}
var landing_flash := 0.0
var bounce_height := 0.0
var carries: Array[float] = []
var homers := 0
var last: Dictionary = {}
var hidden_props: Dictionary = {}
var scoreboards: Array[Dictionary] = []
var zone_draw: Array[Dictionary] = []
var finished_record := false
var fielders: Dictionary = {}
var chasers: Array[Actor] = []
var chase_elapsed := 0.0
var chase_last := Vector2.INF
var catcher: Actor
var caught_total := 0
var ground_rebounded := false

enum Mode { SOLO, NPC, DUO_ALT, DUO_BATCH, STORY, DEMO }
enum Menu { MAIN, SOLO, DUO, DIFFICULTY, PICK_FIRST, PICK_SECOND, RECORDS, DEMO_REPLAY }
const DIFFICULTIES := ["easy", "normal", "hard"]
const DIFFICULTY_LABELS := ["짱짱(초급)", "푸들(중급)", "아마(고급)"]
var mode := Mode.SOLO
var menu := Menu.MAIN
var menu_index := 0
var difficulty := "easy"
var roster: Array[String] = []
var first_char := ""
var second_char := ""
var batting_second := false
var second_carries: Array[float] = []
var second_homers := 0
var points := Vector2i.ZERO
var winner := 0
var round_message := ""
var match_lines: Array[String] = []
var story_reveal := 0
var tour_points: Array[Vector2] = []
var tour_index := 0
var tour_wait := 0.0
var tour_travel := 0.0
var tour_from := Vector2.ZERO
var tour_to := Vector2.ZERO
var tour_returning := false
var exit_map := ""
var exit_at := Vector2.ZERO
var use_exit_event := true

func name_of(id: String) -> String:
	var row: Dictionary = game.data.characters.get(id, {})
	return str(row.get("display_name", row.get("name", id)))

func _build_roster() -> void:
	var fixed: Variant = rules.field.get("char_pick_fixed", [])
	if not (fixed is Array) or fixed.is_empty():
		fixed = rules.field.get("demo_chars", rules.field.get("p2_chars", []))
	var hidden: Variant = rules.field.get("char_pick_hidden", [])
	var flags: Variant = game.save_data.get("flags", {})
	for i in 2:
		var source: Variant = fixed if i == 0 else hidden
		if not source is Array:
			continue
		for item in source.slice(0, 6 if i == 0 else 2):
			var id := str(item)
			if i == 1 and (not flags is Dictionary or not flags.get("unlock_" + id, false)):
				continue
			if game.data.characters.has(id) and not roster.has(id):
				roster.append(id)
	if roster.is_empty():
		roster.append(str(game.player.actor_id))

func _pick_roster() -> Array[String]:
	var choices := roster.duplicate()
	if menu == Menu.PICK_SECOND:
		choices.erase(first_char)
	return choices

func menu_title() -> String:
	match menu:
		Menu.MAIN: return "야구"
		Menu.SOLO: return "혼자서 하기"
		Menu.DUO: return "둘이서 하기"
		Menu.DIFFICULTY: return "난이도 선택"
		Menu.PICK_FIRST: return "1P 캐릭터 선택"
		Menu.PICK_SECOND: return "NPC 캐릭터 선택" if mode == Mode.NPC else "2P 캐릭터 선택"
		Menu.DEMO_REPLAY: return "다시 할래요?"
	return ""

func menu_entries() -> Array[String]:
	match menu:
		Menu.MAIN: return ["혼자서 하기", "둘이서 하기", "최고 기록", "난이도", "경기장 나가기"]
		Menu.SOLO: return ["기록 갱신", "NPC와 하기", "뒤로"]
		Menu.DUO: return ["번갈아 하기", "모아서 하기", "뒤로"]
		Menu.DIFFICULTY:
			var labels: Array[String] = []
			for i in DIFFICULTIES.size():
				labels.append(DIFFICULTY_LABELS[i] + (" (현재)" if DIFFICULTIES[i] == difficulty else ""))
			labels.append("뒤로")
			return labels
		Menu.PICK_FIRST, Menu.PICK_SECOND:
			var labels: Array[String] = []
			if menu == Menu.PICK_SECOND and mode == Mode.NPC and not _pick_roster().is_empty():
				labels.append("랜덤")
			for id in _pick_roster():
				labels.append(name_of(id))
			labels.append("뒤로")
			return labels
		Menu.DEMO_REPLAY: return ["다시 하기", "나가기"]
	return []

func _open_menu(page: Menu) -> void:
	_set_tilt(rules.num("intro_tilt_flat", 1.0))
	menu = page
	menu_index = 0
	if page == Menu.PICK_FIRST:
		menu_index = maxi(0, roster.find(str(game.player.actor_id)))
	elif page == Menu.DIFFICULTY:
		menu_index = maxi(0, DIFFICULTIES.find(difficulty))
	ball_at = rules.tee
	ball_h = rules.tee_height
	_camera(rules.camera, 0.25)
	enter(State.MENU)
	_refresh_menu()

func _refresh_menu() -> void:
	game.ui.set_baseball_menu(menu_title(), menu_entries(), menu_index)

func move_menu(delta: int) -> void:
	if state == State.MENU:
		var count := menu_entries().size()
		if count > 0:
			menu_index = posmod(menu_index + delta, count)
			_refresh_menu()

func menu_back() -> void:
	if state != State.MENU or menu == Menu.MAIN or (mode == Mode.DEMO and menu in [Menu.PICK_FIRST, Menu.DEMO_REPLAY]):
		game.finish_baseball()
		return
	match menu:
		Menu.PICK_SECOND: _open_menu(Menu.PICK_FIRST)
		Menu.PICK_FIRST:
			_open_menu(Menu.DUO if mode in [Mode.DUO_ALT, Mode.DUO_BATCH] else Menu.SOLO)
		_: _open_menu(Menu.MAIN)
	game.play_sfx("ui_close")

func choose(index: int) -> void:
	if state != State.MENU:
		return
	if menu == Menu.RECORDS:
		_open_menu(Menu.MAIN)
		return
	if index < 0 or index >= menu_entries().size():
		return
	var previous := menu
	match menu:
		Menu.MAIN:
			match index:
				0: _open_menu(Menu.SOLO)
				1: _open_menu(Menu.DUO)
				2: _open_menu(Menu.RECORDS)
				3: _open_menu(Menu.DIFFICULTY)
				4: game.finish_baseball()
		Menu.SOLO, Menu.DUO:
			if index == 2:
				menu_back()
			else:
				mode = ([Mode.SOLO, Mode.NPC] if menu == Menu.SOLO else [Mode.DUO_ALT, Mode.DUO_BATCH])[index]
				_open_menu(Menu.PICK_FIRST)
		Menu.DIFFICULTY:
			if index < DIFFICULTIES.size():
				difficulty = DIFFICULTIES[index]
				rules.diff_prefix = "difficulty_" + difficulty + "_"
				game.save_data["baseball_difficulty"] = difficulty
				game.persist_baseball()
			_open_menu(Menu.MAIN)
		Menu.PICK_FIRST, Menu.PICK_SECOND:
			var choices := _pick_roster()
			if index == menu_entries().size() - 1:
				menu_back()
			elif menu == Menu.PICK_FIRST:
				first_char = choices[index]
				if mode in [Mode.SOLO, Mode.DEMO]:
					start_match()
				else:
					_open_menu(Menu.PICK_SECOND)
			else:
				second_char = choices[rng.randi_range(0, choices.size() - 1)] if mode == Mode.NPC and index == 0 else choices[index - int(mode == Mode.NPC)]
				start_match()

		Menu.DEMO_REPLAY:
			if index == 0:
				_open_menu(Menu.PICK_FIRST)
			else:
				game.finish_baseball()
	if is_instance_valid(game.baseball) and state == State.MENU and menu != previous:
		game.play_sfx("ui_select")


func _set_batter(id: String) -> void:
	batter_art = game.data.actor_frames(id, "idle", true)
	waiting_art = game.data.actor_frames(first_char if batting_second else second_char, "idle", true) if mode in [Mode.NPC, Mode.DUO_ALT, Mode.DUO_BATCH] and not second_char.is_empty() else {}
	var overlay := "baseball_a" if id.ends_with("_a") else "baseball_k"
	bat_idle = game.data.actor_frames(overlay, "idle_baseball", false)["frames"]
	bat_swing = game.data.actor_frames(overlay, "swing_baseball", false)["frames"]

func start_match() -> void:
	game.play_sfx("game_start")
	carries.clear()
	second_carries.clear()
	homers = 0
	second_homers = 0
	points = Vector2i.ZERO
	winner = 0
	finished_record = false
	batting_second = false
	last.clear()
	match_lines.clear()
	round_message = ""
	game.ui.set_baseball_menu("", [], 0)
	_start_tour()

func _set_tilt(amount: float) -> void:
	# Legacy applies a 0.30 easing step at 60 Hz and snaps inside 0.01.
	# Its full 0.30-to-1.0 transition visually settles in about 0.20 s.
	game.set_perspective({"factor": clampf(amount, FieldArt.MIN_TILT, 1.0), "duration_sec": 0.15}, "TILT")

func _start_tour() -> void:
	tour_points.clear()
	for row in rules.field.get("intro_pan_points", []):
		if row is Array and row.size() >= 2:
			tour_points.append(Rules.Legacy.vec(row))
	if not bool(rules.field.get("intro_field_tour_enabled", true)) or tour_points.is_empty():
		_finish_tour()
		return
	tour_index = 0
	tour_returning = false
	_set_tilt(rules.num("intro_tilt_flat", 1.0))
	var zoom_time := maxf(_tour_pan_time(), rules.num("intro_zoom_dur_sec", 0.55))
	game._begin_world_zoom(clampf(rules.num("intro_zoom_wide", 0.75), 0.4, 2.0), zoom_time)
	enter(State.INTRO)
	_tour_leg(tour_points[0], zoom_time, _tour_hold())

func _tour_hold() -> float:
	return maxf(0.0, rules.num("intro_hold_sec", 1.0))

func _tour_pan_time() -> float:
	return maxf(0.25, rules.num("intro_pan_dur_sec", 0.9))

func _tour_leg(goal: Vector2, travel: float, hold: float) -> void:
	tour_from = game.camera_pos
	var half := Vector2(game.CAMERA_REFERENCE) * 0.5 / maxf(0.01, game.zoom_target)
	var extent: Vector2 = game.bg.texture.get_size()
	tour_to = Vector2(
		clampf(goal.x, half.x, extent.x - half.x) if extent.x > 2.0 * half.x else extent.x * 0.5,
		clampf(goal.y, half.y, extent.y - half.y) if extent.y > 2.0 * half.y else extent.y - half.y)
	tour_travel = travel
	tour_wait = travel + hold
	elapsed = 0.0
	_camera(tour_from, 0.0)

func _tick_tour() -> void:
	var t := clampf(elapsed / tour_travel, 0.0, 1.0)
	_camera(tour_from.lerp(tour_to, smoothstep(0.0, 1.0, t)), 0.0)
	if elapsed < tour_wait:
		return
	if tour_returning:
		_finish_tour()
		return
	tour_index += 1
	if tour_index >= tour_points.size():
		tour_returning = true
		var return_time := _tour_pan_time() * 1.25
		game._begin_world_zoom(rules.num("intro_zoom_play", 2.0), return_time)
		_tour_leg(rules.camera, return_time, 0.0)
	else:
		_tour_leg(tour_points[tour_index], _tour_pan_time(), _tour_hold())

func _finish_tour() -> void:
	game._begin_world_zoom(rules.num("intro_zoom_play", 2.0), maxf(0.0, rules.num("intro_zoom_end_dur_sec", 0.12)))
	_begin_turn()
	_camera(rules.camera, 0.25)

func _start_turn_change() -> void:
	_camera(rules.camera, 0.25)
	enter(State.TURN_FADE)

func _begin_turn() -> void:
	game.ui.set_fade(0.0, 0.0)
	_set_tilt(rules.num("tilt_compressed", 0.68))
	_set_batter(second_char if batting_second else first_char)
	aim()
	if mode == Mode.NPC and batting_second:
		plan = rules.npc_swing(rng)
		if plan["kind"] == S.POP_FOUL:
			enter(State.SWING)
		else:
			if plan["kind"] == S.POWER:
				game.set_zoom({"val": rules.num("power_swing_zoom_value", 4.0), "duration_sec": rules.num("power_swing_zoom_in_sec", 0.12)})
			enter(State.PAUSE)

func _swings() -> int:
	return maxi(1, int(rules.num("swings", 5)))

func _alternate() -> bool:
	return mode in [Mode.NPC, Mode.DUO_ALT]

func _turn_label() -> String:
	var id := second_char if batting_second else first_char
	return ("%s %s" % ["NPC" if mode == Mode.NPC else "2P", name_of(id)]) if batting_second else ("1P " + name_of(id))

func _award_round() -> void:
	match Rules.compare_scores(carries.back(), second_carries.back()):
		1:
			points.x += 1
			round_message = name_of(first_char) + " 1점!"
		-1:
			points.y += 1
			round_message = name_of(second_char) + " 1점!"
		_: round_message = "동점!"

func _finish_match() -> void:
	var first_m := rules.top_three_meters(carries)
	var second_m := rules.top_three_meters(second_carries)
	var first := name_of(first_char)
	var rival := name_of(second_char)
	if _alternate():
		var bonus := Rules.compare_scores(first_m, second_m)
		points += Vector2i(int(bonus > 0), int(bonus < 0))
		winner = Rules.compare_scores(points.x, points.y)
		match_lines = ["1P %s: %d점 / %dm" % [first, points.x, Rules.nearest_even(first_m)],
			"%s: %d점 / %dm" % [rival, points.y, Rules.nearest_even(second_m)],
			"합계비거리 동점" if bonus == 0 else ("합계비거리 보너스: %s +1점" % (first if bonus > 0 else rival))]
	else:
		winner = Rules.batch_winner(homers, first_m, second_homers, second_m)
		match_lines = ["1P %s: 홈런 %d / %dm" % [first, homers, Rules.nearest_even(first_m)],
			"2P %s: 홈런 %d / %dm" % [rival, second_homers, Rules.nearest_even(second_m)]]
	match_lines.append("무승부!" if winner == 0 else ((first if winner > 0 else rival) + " 승리!"))
	_camera(rules.camera, 0.25)
	enter(State.MATCH_END)

func setup(host, configured: Rules, requested: Dictionary) -> void:
	game = host
	rules = configured
	var requested_map := str(requested.get("return_map", "")).strip_edges()
	exit_map = requested_map if game.data.maps.has(requested_map) else str(rules.field.get("exit_map", "bg_jjangpu"))
	var safe_anchor := Rules.Legacy.vec(rules.field.get("exit_pos"), Vector2(853, 2304))
	exit_at = Rules.Legacy.vec(requested.get("return_pos"), safe_anchor) if game.data.maps.has(requested_map) else safe_anchor
	use_exit_event = requested_map.is_empty() and exit_map == "bg_jjangpu"
	font = game.ui.ui_font
	var images: Array[Texture2D] = game.data.object_frames(game.data.objects.get("ball1", {}))
	ball = images[0] if not images.is_empty() else null
	difficulty = str(rules.diff_prefix.trim_prefix("difficulty_").trim_suffix("_"))
	_build_roster()
	first_char = str(game.player.actor_id)
	_set_batter(first_char)
	rng.randomize()
	for actor in game.actor_nodes:
		if str(actor.actor_id).begins_with("bbscoreboard") or game.on(actor.authored.get("baseball_scoreboard", false)):
			var base: Dictionary = game.data.objects.get(actor.actor_id, {})
			var style: Dictionary = base.get("scoreboard_style", {}).duplicate()
			style.merge(actor.authored.get("scoreboard_style", {}), true)
			scoreboards.append({"actor": actor, "style": style, "visible": actor.visual.visible})
			actor.visual.hide() # Canvas scoreboard owns the image; collision parent remains active.
		elif actor.actor_id in ["ball1", "baseballbat1"] or not rules.create_zone(actor.actor_id, {}, actor.authored).is_empty():
			hidden_props[actor] = actor.visible
			actor.hide()
		elif actor != game.player and not actor.is_prop and actor.visible and not is_instance_valid(actor.following):
			fielders[actor] = actor.position
			actor.clear_motion()
	game.player.clear_motion()
	game.player.position = rules.plate
	game.player.set_dir(str(rules.field.get("batter_face", "right")))
	player_visual_was_visible = game.player.visual.visible
	game.player.visual.hide()
	_camera(rules.camera, 0.35)
	ball_at = rules.tee
	ball_h = rules.tee_height
	for zone in rules.zones:
		if zone.has("rect"):
			zone_draw.append({"texture": zone["texture"], "rect": Rect2(zone["rect"])})
			continue
		var vertices := PackedVector2Array()
		for i in 24:
			vertices.append(zone["center"] + Vector2.from_angle(TAU * float(i) / 24.0) * (zone["radii"] as Vector2))
		var label: String = zone["label"]
		var dim := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14) if not label.is_empty() else Vector2.ZERO
		zone_draw.append({"vertices": vertices, "color": zone["color"], "label": label, "at": zone["center"] + Vector2(-dim.x * 0.5, 5)})

	match str(requested.get("mode", "")).strip_edges().to_lower():
		"story":
			mode = Mode.STORY
			start_match()
		"demo":
			mode = Mode.DEMO
			_open_menu(Menu.PICK_FIRST)
		"record_1p":
			mode = Mode.SOLO
			_open_menu(Menu.PICK_FIRST)
		"record_2p":
			mode = Mode.DUO_BATCH
			_open_menu(Menu.PICK_FIRST)
		"npc_vs":
			mode = Mode.NPC
			_open_menu(Menu.PICK_FIRST)
		_:
			_open_menu(Menu.MAIN)

func close() -> void:
	_stop_power_shake()
	_reset_fielders()
	for entry: Dictionary in scoreboards:
		var actor: Variant = entry["actor"]
		if is_instance_valid(actor):
			actor.visual.visible = entry["visible"]
	scoreboards.clear()
	for actor in hidden_props:
		if is_instance_valid(actor):
			actor.visible = hidden_props[actor]
	hidden_props.clear()
	game.player.visual.visible = player_visual_was_visible
	game.player.select_animation("idle")
	hide()
	queue_free()

func _camera(at: Vector2, smoothing: float) -> void:
	game.camera_target = ""
	game.camera_fixed = at
	game.camera_damping = smoothing

func enter(next: State) -> void:
	state = next
	elapsed = 0.0
	match next:
		State.ARC: game.play_sfx("bat_hit")
		State.MATCH_END: game.play_sfx("game_finish" if winner >= 0 else "game_try_again")
		State.RECORD, State.DEMO_END: game.play_sfx("game_finish")
	if next == State.SWING:
		# Keep the dramatic compression during aim and the wind-up, then
		# release at bat contact (also for a pop foul or NPC swing).
		_set_tilt(1.0)

func _start_power_shake() -> void:
	power_shake_left = maxf(0.0, rules.num("power_swing_shake_sec", 1.0))
	if power_shake_left <= 0.0:
		return
	var existing: Variant = game.ambient.settings.get("shake", {})
	previous_shake = existing.duplicate()
	game.ambient.configure("shake", {
		"amp_px": rules.num("power_swing_shake_amp_px", 50.0),
		"freq_hz": rules.num("power_swing_shake_freq_hz", 16.0),
	}, true)

func _stop_power_shake() -> void:
	if power_shake_left > 0.0:
		game.ambient.configure("shake", previous_shake, not previous_shake.is_empty())
		power_shake_left = 0.0
		previous_shake.clear()

func aim() -> void:
	_reset_fielders()
	landing_result = {}
	landing_flash = 0.0
	ball_at = rules.tee
	ball_h = rules.tee_height
	_camera(rules.camera, 0.25)
	phase = rng.randf_range(0.0, TAU)
	enter(State.AIM)

func input() -> void:
	match state:
		State.MENU:
			choose(menu_index)
		State.INTRO:
			_finish_tour()
		State.AIM:
			locked_dir = angle
			phase = rng.randf_range(0.0, TAU)
			marker = (sin(phase) + 1.0) * 0.5
			enter(State.POWER)
		State.POWER:
			plan = rules.locked_swing(locked_dir, marker, rng)
			enter(State.CONFIRM)
		State.RESULT:
			next_turn()
		State.RECORD, State.MATCH_END:
			_open_menu(Menu.MAIN)
		State.DEMO_END:
			_open_menu(Menu.DEMO_REPLAY)

func next_turn() -> void:
	round_message = ""
	if mode == Mode.SOLO:
		if carries.size() >= _swings():
			finished_record = true
			game.store_baseball_record()
			enter(State.RECORD)
			return
	elif mode == Mode.DEMO:
		if carries.size() >= _swings():
			var hits: Array[String] = []
			for hit in carries:
				hits.append("파울" if hit <= 0.0 else ("%dm" % Rules.nearest_even(hit / maxf(0.1, rules.num("px_per_meter", 7.2)))))
			match_lines = ["타격 기록: " + ", ".join(hits), "거리 합: %dm" % Rules.nearest_even(rules.top_three_meters(carries))]
			_camera(rules.camera, 0.25)
			enter(State.DEMO_END)
			return
	elif mode == Mode.STORY:
		if carries.size() >= _swings():
			_begin_story_npc()
			return
	elif _alternate():
		if batting_second and second_carries.size() >= _swings():
			_finish_match()
			return
		batting_second = not batting_second
		_start_turn_change()
		return
	elif not batting_second and carries.size() >= _swings():
		batting_second = true
		_start_turn_change()
		return
	elif batting_second and second_carries.size() >= _swings():
		_finish_match()
		return
	_begin_turn()

func _begin_story_npc() -> void:
	for _i in _swings():
		var shot := rules.npc_swing(rng)
		second_carries.append(0.0 if shot["is_foul"] else rules.plate.distance_to(shot["land_xy"]))
	story_reveal = 0
	_camera(rules.camera, 0.25)
	enter(State.NPC_SUMMARY)

func _finish_story() -> void:
	var total := rules.top_three_meters(carries)
	var opponent := rules.top_three_meters(second_carries)
	var won := total > opponent or (total == opponent and total > 0.0)
	winner = 1 if won else -1
	match_lines = ["플레이어 홈런 %d / %dm" % [homers, Rules.nearest_even(total)],
		"%s %dm" % [str(rules.field.get("npc_name", "NPC")), Rules.nearest_even(opponent)],
		"승리!" if won else "패배…"]
	if won:
		var win_flag := str(rules.field.get("story_win_flag", "progress_baseball_story"))
		var seed_flag := str(rules.field.get("story_seed_flag", "progress_baseball_seed"))
		if not bool(game.save_data.get(win_flag, 0)):
			game.save_data[win_flag] = 1
			game.save_data[seed_flag] = 1
			game.persist_baseball()
	enter(State.MATCH_END)

func _ground_setup() -> void:
	landing_result = {}
	landing_flash = 0.0
	first_landing = plan["land_xy"]
	ground_from = first_landing
	ground_dir = Vector2.from_angle(deg_to_rad(float(plan["ground_angle_deg"])))
	ground_rebounded = false
	chase_elapsed = maxf(0.02, rules.num("fielder_chase_repath_sec", 0.28))
	_ground_motion(float(plan["carry_px"]), plan["fence_hit"])

func _ground_motion(carry: float, fence_hit: bool) -> void:
	var roll_ratio := rules.num("roll_travel_carry_ratio", 0.062)
	var bounce_h_ratio := rules.num("bounce_height_carry_ratio", 0.028)
	var max_c := maxf(80.0, rules.num("max_carry_px", 720.0))
	var cnt := int(rules.num("bounce_count", 3))
	if fence_hit:
		bounce_dist = maxf(20.0, carry * rules.num("fence_bounce_carry_ratio", 0.14))
		roll_dist = maxf(8.0, carry * roll_ratio * 0.22)
		bounce_count = maxi(1, mini(int(rules.num("fence_bounce_count_max", 2)), cnt))
		bounce_height = clampf(6.0 + carry * bounce_h_ratio * rules.num("fence_bounce_height_mul", 0.55), 5.0, 22.0)
	else:
		bounce_dist = maxf(44.0, carry * rules.num("bounce_travel_carry_ratio", 0.38))
		roll_dist = maxf(14.0, carry * roll_ratio)
		bounce_count = clampi(cnt, 1, 5)
		bounce_height = clampf(9.0 + carry * bounce_h_ratio, 7.0, 36.0)
	bounce_sec = clampf(clampf(0.26 + carry / max_c * 0.11, 0.30, 0.46) *
		rules.num("bounce_duration_mul", 1.3), 0.24, 0.72) / clampf(rules.num("ball_motion_speed_mul", 0.9), 0.05, 4.0)
	roll_done = 0.0

func _reset_fielders() -> void:
	for actor: Actor in fielders:
		if is_instance_valid(actor):
			actor.clear_motion()
			actor.position = fielders[actor]
			actor.previous = actor.position
	chasers.clear()
	catcher = null
	chase_last = Vector2.INF
	chase_elapsed = 0.0

func _reachable(goal: Vector2, from: Vector2) -> Vector2:
	if rules.classify(goal) == Rules.Terrain.INFIELD:
		return goal
	var count := maxi(2, int(goal.distance_to(from) / 3.0))
	for i in range(count - 1, 0, -1):
		var sample := from.lerp(goal, float(i) / float(count))
		if rules.classify(sample) == Rules.Terrain.INFIELD:
			return sample
	return from

func _chase_ball() -> void:
	if not chasers.is_empty() and chase_last.distance_squared_to(ball_at) < pow(rules.num("fielder_chase_repath_ball_move_px", 20.0), 2):
		return
	chase_last = ball_at
	var radius := maxf(40.0, rules.num("fielder_chase_radius_px", 220.0))
	var candidates: Array[Actor] = []
	for actor: Actor in fielders:
		if is_instance_valid(actor) and (chasers.has(actor) or actor.position.distance_squared_to(ball_at) <= radius * radius):
			candidates.append(actor)
	candidates.sort_custom(func(a: Actor, b: Actor) -> bool:
		if chasers.has(a) != chasers.has(b):
			return chasers.has(a)
		return a.position.distance_squared_to(ball_at) < b.position.distance_squared_to(ball_at))
	chasers.assign(candidates.slice(0, clampi(int(rules.num("fielder_chase_max", 3)), 1, 12)))
	for actor in chasers:
		var target := _reachable(ball_at, actor.position)
		if not actor.position.is_equal_approx(target):
			var speed := float(actor.authored.get("move_speed", actor.authored.get("speed", 100.0)))
			actor.motion(PackedVector2Array([target]), maxf(5.0, speed * rules.num("fielder_chase_speed_mul", 0.7)))

func _tick_fielders(dt: float) -> bool:
	if plan["kind"] == S.POP_FOUL or fielders.is_empty():
		return false
	chase_elapsed -= dt
	if chase_elapsed <= 0.0:
		_chase_ball()
		chase_elapsed = maxf(0.02, rules.num("fielder_chase_repath_sec", 0.28))
	if state == State.ARC or ball_h > maxf(0.0, rules.num("fielder_catch_max_height_px", 6.0)):
		return false
	var radius := maxf(8.0, rules.num("fielder_catch_radius_px", 28.0))
	var closest := radius * radius
	var raised := ball_at - Vector2(0, ball_h)
	for actor in chasers:
		var dist := actor.position.distance_squared_to(raised)
		if dist <= closest:
			closest = dist
			catcher = actor
	if catcher == null:
		return false
	catcher.clear_motion()
	caught_total += 1
	for actor in chasers:
		if actor != catcher:
			actor.motion(PackedVector2Array([fielders[actor]]), maxf(10.0, actor.path_speed * 0.65))
	game.play_sfx("item_place")
	enter(State.CATCH)
	return true

func _try_ground_boundary(pos: Vector2, distance: float) -> bool:
	if distance <= 0.001:
		return false
	var terrain := rules.classify(pos)
	var blocked: bool = terrain == Rules.Terrain.FOUL or (terrain == Rules.Terrain.FENCE and
		(not plan["fence_hit"] or distance > maxf(20.0, bounce_dist * 0.95)))
	if not blocked:
		return false
	if ground_rebounded:
		tally()
		return true
	var stride := maxf(2.0, rules.num("fence_trace_step_px", 4.0))
	var previous_dist := maxf(0.0, distance - stride)
	var contact := pos
	while previous_dist > 0.001:
		var sample := ground_from + ground_dir * previous_dist
		if rules.classify(sample) == Rules.Terrain.INFIELD:
			contact = sample
			break
		previous_dist -= stride
	ground_from = contact
	ball_at = contact
	ground_dir = -ground_dir
	ground_rebounded = true
	plan["fence_hit"] = true
	_ground_motion(maxf(8.0, distance), true)
	game.play_sfx("bump")
	enter(State.BOUNCE)
	return true

func _score_touchdown(at: Vector2) -> void:
	# Only the first arc-to-ground contact can activate a field zone.
	landing_result = rules.score(plan, at, rules.plate.distance_to(at))
	if not str(landing_result["label"]).is_empty():
		landing_result["zone_at"] = at
		landing_flash = 0.55

func tally() -> void:
	ball_h = 0.0
	last = landing_result
	if batting_second:
		second_carries.append(float(last["carry_px"]))
		second_homers += int(last["is_home_run"])
		if _alternate():
			_award_round()
	else:
		carries.append(float(last["carry_px"]))
		homers += int(last["is_home_run"])
	enter(State.RESULT)

func tick(dt: float) -> void:
	landing_flash = maxf(0.0, landing_flash - dt)
	if power_shake_left > 0.0:
		if power_shake_left <= dt:
			_stop_power_shake()
		else:
			power_shake_left -= dt
	elapsed += dt
	if state in [State.ARC, State.BOUNCE, State.ROLL] and _tick_fielders(dt):
		queue_redraw()
		return
	match state:
		State.INTRO:
			_tick_tour()
		State.TURN_FADE:
			var fade_out := maxf(0.01, rules.num("p2_switch_fade_out_sec", 0.25))
			var hold := maxf(0.0, rules.num("p2_switch_fade_hold_sec", 0.08))
			var fade_in := maxf(0.01, rules.num("p2_switch_fade_in_sec", 0.25))
			if elapsed < fade_out:
				game.ui.set_fade(elapsed / fade_out, 0.0)
			else:
				if elapsed - dt < fade_out:
					_reset_fielders()
					_set_batter(second_char if batting_second else first_char)
					ball_at = rules.tee
					ball_h = rules.tee_height
				var visible_fraction := clampf((elapsed - fade_out - hold) / fade_in, 0.0, 1.0)
				game.ui.set_fade(1.0 - visible_fraction, 0.0)
				if visible_fraction >= 1.0:
					_begin_turn()
		State.AIM, State.POWER:
			var limit := maxf(0.0, rules.num("gauge_time_limit_sec", 5.0))
			var timer := clampf(elapsed / limit, 0.0, 1.0) if limit > 0.0 else 0.0
			var multiplier := lerpf(1.0, clampf(rules.num("gauge_sweep_end_speed_mul", 1.5), 1.0, 3.0), timer)
			var aiming := state == State.AIM
			var hz := rules.num("dir_sweep_hz" if aiming else "pwr_sweep_hz", 2.0)
			hz *= rules.num(rules.diff_prefix + ("dir_speed_mul" if aiming else "pwr_speed_mul"), 1.0)
			phase += TAU * hz * dt * multiplier
			if aiming:
				angle = sin(phase) * rules.num("fan_half_deg", 22.0)
			else:
				marker = (sin(phase) + 1.0) * 0.5
			if limit > 0.0 and elapsed >= limit:
				input()
		State.CONFIRM:
			if elapsed >= rules.num("pwr_confirm_hold_sec", 1.0):
				if plan["kind"] == S.POP_FOUL:
					enter(State.SWING)
				else:
					if plan["kind"] == S.POWER:
						game.set_zoom({"val": rules.num("power_swing_zoom_value", 4.0), "duration_sec": rules.num("power_swing_zoom_in_sec", 0.12)})
					enter(State.PAUSE)
		State.PAUSE:
			var pause_key := "power_swing_pause_sec" if plan["kind"] == S.POWER else "normal_swing_pause_sec"
			if elapsed >= rules.num(pause_key, 0.5):
				enter(State.SWING)
		State.SWING:
			var dur := 0.38 if plan["kind"] == S.POP_FOUL else maxf(0.05, rules.num("swing_anim_base_sec", 0.45)) / maxf(0.01, rules.num("swing_speed_mul", 3.0))
			if elapsed >= dur:
				if plan["kind"] == S.POWER:
					game.set_zoom({"val": rules.num("intro_zoom_play", 2.0), "duration_sec": rules.num("power_swing_zoom_restore_sec", 0.12)})
					_start_power_shake()
				_ground_setup()
				enter(State.ARC)
		State.ARC:
			var ratio := clampf(elapsed / maxf(0.01, float(plan["seconds"])), 0.0, 1.0)
			ball_at = rules.tee.lerp(first_landing, ratio)
			ball_h = rules.tee_height * (1.0 - ratio) + 4.0 * float(plan["peak"]) * ratio * (1.0 - ratio)
			if ratio >= 1.0:
				_score_touchdown(ball_at)
				if plan["kind"] == S.POP_FOUL or (plan["is_foul"] and mode == Mode.NPC and batting_second) or (float(plan["carry_px"]) <= 8.0 and not plan["fence_hit"]):
					tally()
				else:
					enter(State.BOUNCE)
		State.BOUNCE:
			var fraction := clampf(elapsed / (bounce_sec * bounce_count), 0.0, 1.0)
			var pos := ground_from + ground_dir * bounce_dist * fraction
			if not _try_ground_boundary(pos, bounce_dist * fraction):
				ball_at = pos
				ball_h = bounce_height * maxf(0.1, 1.0 - fraction * 0.88) * absf(sin(PI * fraction * bounce_count))
				if fraction >= 1.0:
					enter(State.ROLL)
		State.ROLL:
			var left := maxf(0.0, 1.0 - roll_done / maxf(1.0, roll_dist))
			var speed := lerpf(rules.num("roll_speed_min", 52.0), rules.num("roll_speed_max", 108.0),
				pow(left, rules.num("roll_speed_exp", 0.55))) * clampf(rules.num("ball_motion_speed_mul", 0.9), 0.05, 4.0)
			roll_done = minf(roll_dist, roll_done + dt * speed)
			var pos := ground_from + ground_dir * (bounce_dist + roll_done)
			if not _try_ground_boundary(pos, bounce_dist + roll_done):
				ball_at = pos
				ball_h = 1.2 + 0.8 * absf(sin(elapsed * 12.0)) * left
				if roll_done >= roll_dist:
					tally()
		State.NPC_SUMMARY:
			if elapsed >= maxf(0.05, rules.num("npc_flash_sec", 0.55)):
				elapsed = 0.0
				story_reveal += 1
				if story_reveal >= second_carries.size():
					_finish_story()
		State.CATCH:
			var decel := maxf(0.05, rules.num("fielder_stop_decay_sec", 0.2))
			for actor in chasers:
				if actor != catcher:
					actor.path_speed = maxf(0.0, actor.path_speed - 80.0 * dt / decel)
			if is_instance_valid(catcher):
				ball_at = catcher.position + Vector2(8.0 if catcher.right else -8.0, 0)
				ball_h = 9.0
			if elapsed >= maxf(0.05, rules.num("fielder_catch_hold_sec", 0.4)):
				tally()
		State.RESULT:
			if elapsed >= rules.num("result_hold_sec", 2.5):
				next_turn()
	if state in [State.ARC, State.BOUNCE, State.ROLL, State.CATCH]:
		# Follow the ground contact/shadow; centering on the ball itself
		# hides part of the authored arc at the top of the screen.
		_camera(ball_at, 0.07)
	queue_redraw()

func caption() -> String:
	match state:
		State.MENU: return ""
		State.INTRO: return "야구 경기장 · 터치해서 시작"
		State.TURN_FADE: return _turn_label() + " 차례!"
		State.AIM: return "%s %d/%d · 방향 맞추기" % [_turn_label(), (second_carries.size() if batting_second else carries.size()) + 1, _swings()]
		State.POWER: return "파워를 맞춰 누르기"
		State.CONFIRM, State.PAUSE: return _turn_label() + (" · 초강력 타격!" if plan.get("kind") == S.POWER else " · 스윙!")
		State.CATCH: return "공을 잡았어요!"
		State.DEMO_END: return "결과 · 터치해서 계속"
		State.NPC_SUMMARY: return "%s %d/%d · %dm" % [str(rules.field.get("npc_name", "NPC")), story_reveal + 1,
			_swings(), Rules.nearest_even(second_carries[story_reveal] / maxf(0.1, rules.num("px_per_meter", 7.2)))]
		State.RESULT:
			var outcome := "파울" if last["is_foul"] else "홈런!" if last["is_home_run"] else "%dm" % roundi(float(last["meters"]))
			return outcome + (" · " + last["label"] if not str(last["label"]).is_empty() else "") + (" · " + round_message if not round_message.is_empty() else "")
		State.RECORD: return "기록 %dm · 홈런 %d · 터치해서 계속" % [Rules.nearest_even(rules.top_three_meters(carries)), homers]
		State.MATCH_END: return "경기 종료 · 터치해서 계속"
	return ""

func scoreboard_lines() -> Array[String]:
	if state == State.MENU:
		return []
	var p1 := Rules.nearest_even(rules.top_three_meters(carries))
	var p2 := Rules.nearest_even(rules.top_three_meters(second_carries))
	var active := state not in [State.RECORD, State.MATCH_END, State.DEMO_END, State.NPC_SUMMARY]
	var live_first := " 경기중" if active and not batting_second else ""
	var live_second := " 경기중" if active and batting_second else ""
	var attempts := second_carries.size() if batting_second else carries.size()
	if _alternate():
		return ["라운드 %d/%d" % [mini(attempts + 1, _swings()), _swings()],
			"1P %d점 합계%dm%s" % [points.x, p1, live_first],
			"%s %d점 합계%dm%s" % ["NPC" if mode == Mode.NPC else "2P", points.y, p2, live_second]]
	return ["세트 %d/%d" % [mini(attempts, _swings()), _swings()],
		"1P 홈런 %d 합계%dm%s" % [homers, p1, live_first],
		"2P 홈런 %d 합계%dm%s" % [second_homers, p2, live_second]]

func scoreboard() -> String:
	if not scoreboards.is_empty():
		return "" # Retain a compact fallback for maps that omit a scoreboard.
	if mode not in [Mode.NPC, Mode.DUO_ALT, Mode.DUO_BATCH] or state in [State.MENU, State.MATCH_END]:
		return ""
	if _alternate():
		return "1P %d : %d %s" % [points.x, points.y, "NPC" if mode == Mode.NPC else "2P"]
	return "홈런  %d : %d" % [homers, second_homers]

func _draw_upright(sprite: Texture2D, at: Vector2, flip: bool, anchor: Vector2) -> void:
	var basis: Transform2D = game.world.transform
	# The image stays upright; its center/foot still uses the projected field.
	var upright := Transform2D(Vector2(-1.0 if flip else 1.0, 0.0),
		Vector2(-basis.y.x, basis.x.x) / basis.y.y, at.round())
	draw_set_transform_matrix(upright)
	draw_texture(sprite, -anchor)
	draw_set_transform(Vector2.ZERO)

func _draw_actor_at(art: Dictionary, foot: Vector2) -> void:
	var frames: Array = art.get("frames", [])
	if frames.is_empty():
		return
	var sprite: Texture2D = frames[0]
	var dim := sprite.get_size()
	_draw_upright(sprite, foot, art.get("flip", false), Vector2(dim.x * 0.5, dim.y))

func _draw() -> void:
	if rules == null:
		return
	for zone in zone_draw:
		if zone.has("texture"):
			draw_texture_rect(zone["texture"], zone["rect"], false)
			continue
		draw_colored_polygon(zone["vertices"], zone["color"])
		if not str(zone["label"]).is_empty():
			draw_string(font, zone["at"], zone["label"], HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14, Color.WHITE)
	if landing_flash > 0.0 and landing_result.has("zone_at"):
		var at: Vector2 = landing_result["zone_at"]
		var radius := 7.0 + smoothstep(0.0, 0.55, 0.55 - landing_flash) * 5.0
		draw_arc(at, radius + 1.0, 0.0, TAU, 24, Color("#382834"), 3.0, true)
		draw_arc(at, radius, 0.0, TAU, 24, Color("#fff3bd"), 2.0, true)
	if state in [State.AIM, State.POWER] and bool(rules.field.get("fan_half_guide_visible", true)):
		var half_angle := deg_to_rad(rules.num("fan_half_deg", 22.0))
		var length := clampf(rules.num("max_carry_px", 720.0), 120.0, 1800.0)
		for sign_: float in [-1.0, 1.0]:
			draw_line(rules.tee, rules.tee + Vector2.from_angle(sign_ * half_angle) * length, Color8(255, 220, 80), 2.0)
	if not waiting_art.is_empty():
		var off := Rules.Legacy.vec(rules.field.get("wait_opponent_offset"), Vector2(-30, 22))
		_draw_actor_at(waiting_art, rules.plate + off)
	_draw_actor_at(batter_art, rules.plate)
	var texture: Texture2D
	if state == State.SWING and not bat_swing.is_empty():
		texture = bat_swing[mini(bat_swing.size() - 1, int(elapsed * 30))]
	elif not bat_idle.is_empty():
		texture = bat_idle[0]
	if texture != null:
		var dim := texture.get_size()
		_draw_upright(texture, rules.plate, false, Vector2(dim.x * 0.5, dim.y))
	draw_circle(ball_at, 2.0, Color(0.1, 0.1, 0.1, 0.45))
	var visible_at := (ball_at - Vector2(0, ball_h)).round()
	if ball != null:
		_draw_upright(ball, visible_at, false, ball.get_size() * 0.5)
	else:
		draw_circle(visible_at, 2.5, Color.WHITE)

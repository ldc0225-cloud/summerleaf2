extends Node2D
const Rules := preload("res://runtime/baseball_rules.gd")
const S := Rules.Swing
enum State { MENU, AIM, POWER, CONFIRM, PAUSE, SWING, ARC, BOUNCE, ROLL, RESULT, RECORD, MATCH_END }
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
var bounce_dist := 0.0
var roll_dist := 0.0
var roll_done := 0.0
var bounce_count := 0
var bounce_sec := 0.3
var ground_from: Vector2
var ground_dir: Vector2
var first_landing: Vector2
var bounce_height := 0.0
var carries: Array[float] = []
var homers := 0
var last: Dictionary = {}
var hidden_props: Dictionary = {}
var zone_draw: Array[Dictionary] = []
var finished_record := false

enum Mode { SOLO, NPC, DUO_ALT, DUO_BATCH }
enum Menu { MAIN, SOLO, DUO, DIFFICULTY, PICK_FIRST, PICK_SECOND, RECORDS }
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
	return []

func _open_menu(page: Menu) -> void:
	menu = page
	menu_index = 0
	if page == Menu.PICK_FIRST:
		menu_index = maxi(0, roster.find(str(game.player.actor_id)))
	elif page == Menu.DIFFICULTY:
		menu_index = maxi(0, DIFFICULTIES.find(difficulty))
	ball_at = rules.tee
	ball_h = rules.num("tee_height", 16)
	_camera(rules.camera, 0.25)
	enter(State.MENU)
	_refresh_menu()
	if page == Menu.RECORDS:
		game.ui.show_baseball_scores(game.save_data.get("baseball_records", []), "A로 돌아가기")

func _refresh_menu() -> void:
	game.ui.set_baseball_menu(menu_title(), menu_entries(), menu_index)

func move_menu(delta: int) -> void:
	if state == State.MENU:
		var count := menu_entries().size()
		if count > 0:
			menu_index = posmod(menu_index + delta, count)
			_refresh_menu()

func menu_back() -> void:
	if state != State.MENU or menu == Menu.MAIN:
		game.finish_baseball()
		return
	match menu:
		Menu.PICK_SECOND: _open_menu(Menu.PICK_FIRST)
		Menu.PICK_FIRST:
			_open_menu(Menu.DUO if mode in [Mode.DUO_ALT, Mode.DUO_BATCH] else Menu.SOLO)
		_: _open_menu(Menu.MAIN)

func choose(index: int) -> void:
	if state != State.MENU:
		return
	if menu == Menu.RECORDS:
		_open_menu(Menu.MAIN)
		return
	if index < 0 or index >= menu_entries().size():
		return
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
				if mode == Mode.SOLO:
					start_match()
				else:
					_open_menu(Menu.PICK_SECOND)
			else:
				second_char = choices[rng.randi_range(0, choices.size() - 1)] if mode == Mode.NPC and index == 0 else choices[index - int(mode == Mode.NPC)]
				start_match()

func _set_batter(id: String) -> void:
	batter_art = game.data.actor_frames(id, "idle", true)
	waiting_art = game.data.actor_frames(first_char if batting_second else second_char, "idle", true) if mode != Mode.SOLO and not second_char.is_empty() else {}
	var overlay := "baseball_a" if id.ends_with("_a") else "baseball_k"
	bat_idle = game.data.actor_frames(overlay, "idle_baseball", false)["frames"]
	bat_swing = game.data.actor_frames(overlay, "swing_baseball", false)["frames"]

func start_match() -> void:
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
	_begin_turn()

func _begin_turn() -> void:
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
	game.ui.show_baseball_lines(match_lines)
	enter(State.MATCH_END)

func setup(host, configured: Rules, requested: Dictionary) -> void:
	game = host
	rules = configured
	font = game.ui.ui_font
	var images: Array[Texture2D] = game.data.object_frames(game.data.objects.get("ball1", {}))
	ball = images[0] if not images.is_empty() else null
	difficulty = str(rules.diff_prefix.trim_prefix("difficulty_").trim_suffix("_"))
	_build_roster()
	first_char = str(game.player.actor_id)
	_set_batter(first_char)
	rng.randomize()
	for actor in game.actor_nodes:
		if actor.actor_id in ["ball1", "baseballbat1"] or str(actor.actor_id).begins_with("bbzone_"):
			hidden_props[actor] = actor.visible
			actor.hide()
	game.player.clear_motion()
	game.player.position = rules.plate
	game.player.set_dir(str(rules.field.get("batter_face", "right")))
	player_visual_was_visible = game.player.visual.visible
	game.player.visual.hide()
	_camera(rules.camera, 0.35)
	ball_at = rules.tee
	ball_h = rules.num("tee_height", 16)
	for zone in rules.zones:
		if zone.has("rect"):
			continue
		var vertices := PackedVector2Array()
		for i in 24:
			vertices.append(zone["center"] + Vector2.from_angle(TAU * float(i) / 24.0) * (zone["radii"] as Vector2))
		var label: String = zone["label"]
		var dim := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14) if not label.is_empty() else Vector2.ZERO
		zone_draw.append({"vertices": vertices, "color": zone["color"], "label": label, "at": zone["center"] + Vector2(-dim.x * 0.5, 5)})

	match str(requested.get("mode", "")).to_lower():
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

func aim() -> void:
	ball_at = rules.tee
	ball_h = rules.num("tee_height", 16)
	_camera(rules.camera, 0.25)
	phase = rng.randf_range(0.0, TAU)
	enter(State.AIM)

func input() -> void:
	match state:
		State.MENU:
			choose(menu_index)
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

func next_turn() -> void:
	round_message = ""
	if mode == Mode.SOLO:
		if carries.size() >= _swings():
			finished_record = true
			game.store_baseball_record()
			enter(State.RECORD)
			return
	elif _alternate():
		if batting_second and second_carries.size() >= _swings():
			_finish_match()
			return
		batting_second = not batting_second
	elif not batting_second and carries.size() >= _swings():
		batting_second = true
	elif batting_second and second_carries.size() >= _swings():
		_finish_match()
		return
	_begin_turn()

func _ground_setup() -> void:
	first_landing = plan["land_xy"]
	ground_from = first_landing
	ground_dir = Vector2.from_angle(deg_to_rad(float(plan["ground_angle_deg"])))
	var carry: float = plan["carry_px"]
	var roll_ratio := rules.num("roll_travel_carry_ratio", 0.062)
	var bounce_h_ratio := rules.num("bounce_height_carry_ratio", 0.028)
	var max_c := maxf(80.0, rules.num("max_carry_px", 720.0))
	var cnt := int(rules.num("bounce_count", 3))
	if plan["fence_hit"]:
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

func tally() -> void:
	ball_h = 0.0
	last = rules.score(plan, ball_at, rules.plate.distance_to(first_landing))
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
	elapsed += dt
	match state:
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
				game.set_zoom({"val": rules.num("intro_zoom_play", 2.0), "duration_sec": rules.num("power_swing_zoom_restore_sec", 0.12)})
				_ground_setup()
				enter(State.ARC)
		State.ARC:
			var ratio := clampf(elapsed / maxf(0.01, float(plan["seconds"])), 0.0, 1.0)
			ball_at = rules.tee.lerp(first_landing, ratio)
			ball_h = rules.num("tee_height", 16) * (1.0 - ratio) + 4.0 * float(plan["peak"]) * ratio * (1.0 - ratio)
			if ratio >= 1.0:
				if plan["kind"] == S.POP_FOUL or (plan["is_foul"] and mode == Mode.NPC and batting_second) or (float(plan["carry_px"]) <= 8.0 and not plan["fence_hit"]):
					tally()
				else:
					enter(State.BOUNCE)
		State.BOUNCE:
			var fraction := clampf(elapsed / (bounce_sec * bounce_count), 0.0, 1.0)
			var pos := ground_from + ground_dir * bounce_dist * fraction
			if rules.classify(pos) == Rules.Terrain.FENCE and not plan["is_home_run"] and fraction > 0.0:
				tally()
			else:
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
			if rules.classify(pos) == Rules.Terrain.FENCE and not plan["is_home_run"]:
				tally()
			else:
				ball_at = pos
				ball_h = 1.2 + 0.8 * absf(sin(elapsed * 12.0)) * left
				if roll_done >= roll_dist:
					tally()
		State.RESULT:
			if elapsed >= rules.num("result_hold_sec", 2.5):
				next_turn()
	if state in [State.ARC, State.BOUNCE, State.ROLL]:
		_camera(ball_at - Vector2(0, ball_h * 0.35), 0.2)
	queue_redraw()

func caption() -> String:
	match state:
		State.MENU: return ""
		State.AIM: return "%s %d/%d · 방향 맞추기" % [_turn_label(), (second_carries.size() if batting_second else carries.size()) + 1, _swings()]
		State.POWER: return "파워를 맞춰 누르기"
		State.CONFIRM, State.PAUSE: return _turn_label() + (" · 초강력 타격!" if plan.get("kind") == S.POWER else " · 스윙!")
		State.RESULT:
			var outcome := "파울" if last["is_foul"] else "홈런!" if last["is_home_run"] else "%dm" % roundi(float(last["meters"]))
			return outcome + (" · " + last["label"] if not str(last["label"]).is_empty() else "") + (" · " + round_message if not round_message.is_empty() else "")
		State.RECORD: return "기록 %dm · 홈런 %d · A로 계속" % [Rules.nearest_even(rules.top_three_meters(carries)), homers]
		State.MATCH_END: return "경기 종료 · A로 계속"
	return ""

func scoreboard() -> String:
	if mode == Mode.SOLO or state in [State.MENU, State.MATCH_END]:
		return ""
	if _alternate():
		return "1P %d : %d %s" % [points.x, points.y, "NPC" if mode == Mode.NPC else "2P"]
	return "홈런  %d : %d" % [homers, second_homers]

func _draw_actor_at(art: Dictionary, foot: Vector2) -> void:
	var frames: Array = art.get("frames", [])
	if frames.is_empty():
		return
	var sprite: Texture2D = frames[0]
	var dim := sprite.get_size()
	var pos := (foot - Vector2(dim.x * 0.5, dim.y)).round()
	if art.get("flip", false):
		draw_set_transform(pos + Vector2(dim.x, 0), 0.0, Vector2(-1, 1))
		draw_texture(sprite, Vector2.ZERO)
		draw_set_transform(Vector2.ZERO)
	else:
		draw_texture(sprite, pos)

func _draw() -> void:
	if rules == null:
		return
	for zone in zone_draw:
		draw_colored_polygon(zone["vertices"], zone["color"])
		if not str(zone["label"]).is_empty():
			draw_string(font, zone["at"], zone["label"], HORIZONTAL_ALIGNMENT_LEFT, -1.0, 14, Color.WHITE)
	if state == State.AIM:
		var direction := Vector2.from_angle(deg_to_rad(angle))
		var tip := rules.tee + direction * 68.0 - Vector2(0, ball_h)
		draw_line(rules.tee - Vector2(0, ball_h), tip, Color.GOLD, 2.0)
		draw_colored_polygon(PackedVector2Array([tip + direction * 5, tip - direction * 7 + direction.orthogonal() * 4,
			tip - direction * 7 - direction.orthogonal() * 4]), Color.GOLD)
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
		draw_texture(texture, (rules.plate - Vector2(dim.x * 0.5, dim.y)).round())
	draw_circle(ball_at, 2.0, Color(0.1, 0.1, 0.1, 0.45))
	var visible_at := (ball_at - Vector2(0, ball_h)).round()
	if ball != null:
		draw_texture(ball, visible_at - ball.get_size() * 0.5)
	else:
		draw_circle(visible_at, 2.5, Color.WHITE)

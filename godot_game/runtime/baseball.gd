extends Node2D
const Rules := preload("res://runtime/baseball_rules.gd")
const S := Rules.Swing
enum State { MENU, AIM, POWER, CONFIRM, PAUSE, SWING, ARC, BOUNCE, ROLL, RESULT, RECORD }
var state := State.MENU
var rules: Rules
var game
var rng := RandomNumberGenerator.new()
var font: Font
var ball: Texture2D
var bat_idle: Array[Texture2D]
var bat_swing: Array[Texture2D]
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

func setup(host, configured: Rules) -> void:
	game = host
	rules = configured
	font = game.ui.ui_font
	var images: Array[Texture2D] = game.data.object_frames(game.data.objects.get("ball1", {}))
	ball = images[0] if not images.is_empty() else null
	var adult: bool = str(game.player.actor_id).ends_with("_a")
	var overlay := "baseball_a" if adult else "baseball_k"
	bat_idle = game.data.actor_frames(overlay, "idle_baseball", false)["frames"]
	bat_swing = game.data.actor_frames(overlay, "swing_baseball", false)["frames"]
	rng.randomize()
	for actor in game.actor_nodes:
		if actor.actor_id in ["ball1", "baseballbat1"] or str(actor.actor_id).begins_with("bbzone_"):
			hidden_props[actor] = actor.visible
			actor.hide()
	game.player.clear_motion()
	game.player.position = rules.plate
	game.player.set_dir("right")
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

func close() -> void:
	for actor in hidden_props:
		if is_instance_valid(actor):
			actor.visible = hidden_props[actor]
	hidden_props.clear()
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
			aim()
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
		State.RECORD:
			game.finish_baseball()

func next_turn() -> void:
	if carries.size() >= maxi(1, int(rules.num("swings", 5))):
		finished_record = true
		game.store_baseball_record()
		enter(State.RECORD)
	else:
		aim()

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
	carries.append(float(last["carry_px"]))
	homers += 1 if last["is_home_run"] else 0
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
				if plan["kind"] == S.POP_FOUL or (float(plan["carry_px"]) <= 8.0 and not plan["fence_hit"]):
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
		State.MENU: return "기록 갱신 · A 또는 화면을 눌러 시작"
		State.AIM: return "타격 %d/%d · 방향을 맞춰 누르기" % [carries.size() + 1, int(rules.num("swings"))]
		State.POWER: return "파워를 맞춰 누르기"
		State.CONFIRM, State.PAUSE: return "초강력 타격!" if plan.get("kind") == S.POWER else "스윙!"
		State.RESULT:
			var outcome := "파울" if last["is_foul"] else "홈런!" if last["is_home_run"] else "%dm" % roundi(float(last["meters"]))
			return outcome + (" · " + last["label"] if not str(last["label"]).is_empty() else "")
		State.RECORD: return "기록 %dm · 홈런 %d · A로 퇴장" % [roundi(rules.top_three_meters(carries)), homers]
	return ""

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

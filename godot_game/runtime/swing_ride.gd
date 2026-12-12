extends Node2D
const Legacy := preload("res://runtime/legacy_data.gd")
const FieldArt := preload("res://runtime/field_art.gd")
enum State { IDLE, APPROACH, MOUNT, RIDE, JUMP, DISMOUNT, DONE }
var state := State.IDLE
var game
var cfg: Dictionary
var poses: Array[Texture2D] = []
var arrows: Array[Texture2D]
var anchor: Vector2
var seat: Vector2
var seat_height := 0.0
var depth_unit := 0.0
var depth_ratio := 0.0
var clock := 0.0
var elapsed := 0.0
var power := 0.0
var stop_elapsed := 0.0
var taps: Array[float] = []
var press_at := -1.0
var press_ratio := 0.0
var from := Vector2.ZERO
var dry_bank := Vector2.ZERO
var to := Vector2.ZERO
var dismount_height := 0.0
var jump_height := 0.0
var base_height := 0.0
var jump_length := 0.0
var jump_level := 0
var projection_skew := 0.0
var projection_tilt := 1.0

func setup(host) -> bool:
	game = host
	cfg = game.data.swing_defaults
	if cfg.is_empty():
		return false
	anchor = Legacy.vec(cfg["SWING_BASE_XY"])
	for key: String in ["SWING_IMG_IDLE", "SWING_IMG_FORWARD", "SWING_IMG_BACK"]:
		poses.append(game.data.texture(str(cfg[key]).trim_prefix("assets/")))
	arrows = game.data.frames_in(str(cfg["SWING_JUMP_ARROW_FX_DIR"]).trim_prefix("assets/"))
	update_seat()
	return true

func val(key: String) -> float:
	return float(cfg[key])

func active() -> bool:
	return state != State.IDLE

func update_seat() -> void:
	var a := val("SWING_A_HEIGHT")
	var length := maxf(1.0, a - val("SWING_B_REST_HEIGHT"))
	var amp := val("SWING_THETA0_RAD") * (power if active() else exp(-clock / maxf(0.2, val("SWING_DAMP_TAU_SEC"))))
	var angle := amp * cos(TAU * val("SWING_HZ") * clock)
	depth_unit = sin(angle)
	var peak := absf(sin(amp))
	depth_ratio = depth_unit / peak if peak > 0.00001 else 0.0
	seat_height = a - length * cos(angle)
	var multiplier := val("SWING_DEPTH_TO_Y_FORWARD") if depth_unit >= 0.0 else val("SWING_DEPTH_TO_Y_BACK")
	seat = anchor + Vector2(0, depth_unit * length * multiplier)
	queue_redraw()

var landed_jump := false

func begin() -> void:
	landed_jump = false
	state = State.APPROACH
	elapsed = 0.0
	stop_elapsed = 0.0
	taps.clear()
	press_at = -1.0
	power = 0.0
	jump_level = 0
	dry_bank = game.player.position
	base_height = game.player.height_offset
	update_seat()

func jump_ready() -> bool:
	return state == State.RIDE and power >= val("SWING_JUMP_POWER_THRESH") and depth_ratio <= -val("SWING_JUMP_BACK_PEAK_FRAC")

func input_down() -> void:
	if state != State.RIDE:
		return
	if jump_ready():
		press_at = clock
		press_ratio = depth_ratio
	else:
		taps.append(clock)

func input_up() -> void:
	if state != State.RIDE or press_at < 0.0:
		return
	var held := clock - press_at
	press_at = -1.0
	if held < val("SWING_JUMP_MIN_HOLD_MS") * 0.001:
		taps.append(clock)
		return
	if depth_ratio < val("SWING_JUMP_RELEASE_FRAC"):
		return
	var threshold := clampf(val("SWING_JUMP_PRESS_FRAC"), 0.1, 0.999)
	var accuracy := clampf((minf(-press_ratio, depth_ratio) - threshold) / (1.0 - threshold), 0.0, 1.0)
	var levels := clampi(int(cfg["SWING_JUMP_LEVELS"]), 2, 20)
	jump_level = 1 + roundi(accuracy * float(levels - 1))
	var distance := lerpf(val("SWING_JUMP_DIST_MIN_STEP_PX"), val("SWING_JUMP_DIST_MAX_STEP_PX"), float(jump_level - 1) / float(levels - 1))
	state = State.JUMP
	game.play_sfx("whoosh")
	elapsed = 0.0
	from = game.player.position
	to = dry_bank
	for ratio: float in [1.0, 0.8, 0.6, 0.45, 0.3]:
		var dest := from + Vector2(0, distance * ratio)
		if game._walkable(dest):
			to = dest
			break
	jump_length = clampf(from.distance_to(to) * 0.015, 0.22, 0.52)
	jump_height = maxf(0.0, seat_height + val("SWING_RIDE_SEAT_HEIGHT_OFFSET_PX"))
	game.player.height_offset = base_height

func cancel() -> void:
	_dismount(dry_bank)

func _dismount(destination: Vector2) -> void:
	from = game.player.position
	to = destination
	dismount_height = game.player.height_offset + game.player.ground_jump
	game.player.ground_jump = 0.0
	state = State.DISMOUNT
	elapsed = 0.0
	press_at = -1.0

func end() -> void:
	state = State.IDLE
	# Leave the swing at rest after the player dismounts.
	clock = val("SWING_DAMP_TAU_SEC") * 10.0
	power = 0.0
	game.player.ground_jump = 0.0
	game.player.height_offset = base_height
	game.player.refresh_height()
	game.player.select_animation("idle")

func tick(dt: float) -> void:
	clock += dt
	update_seat()
	if state == State.IDLE or state == State.DONE:
		return
	elapsed += dt
	var player = game.player
	var anim := "seating"
	var height := maxf(0.0, seat_height + val("SWING_RIDE_SEAT_HEIGHT_OFFSET_PX"))
	match state:
		State.APPROACH:
			anim = "walk"
			var before: Vector2 = player.position
			if before.distance_to(seat) <= val("SWING_RIDE_MOUNT_DIST"):
				state = State.MOUNT
				elapsed = 0.0
				from = before
				player.set_dir("left")
			else:
				var delta := before.direction_to(seat) * (96.0 * dt)
				game._walk_delta(delta)
				if elapsed > 2.0 and player.position.distance_to(seat) > val("SWING_RIDE_MOUNT_DIST"):
					cancel()
		State.MOUNT:
			var t := clampf(elapsed * 60.0 / maxf(1.0, val("SWING_RIDE_MOUNT_FRAMES")), 0.0, 1.0)
			player.position = from.lerp(seat, t)
			player.height_offset = lerpf(base_height, height, t)
			if t >= 1.0:
				state = State.RIDE
				elapsed = 0.0
		State.RIDE:
			var window := clampf(val("SWING_RIDE_PUMP_WINDOW_SEC"), 0.2, 2.0)
			while not taps.is_empty() and clock - taps[0] > window:
				taps.pop_front()
			var pumping := float(taps.size()) / window >= val("SWING_RIDE_PUMP_CPS")
			var delta := val("SWING_RIDE_ACCEL_PER_SEC") if pumping else -val("SWING_RIDE_DECAY_PER_SEC")
			power = clampf(power + delta * dt, 0.0, val("SWING_RIDE_POWER_MAX"))
			stop_elapsed = stop_elapsed + dt if power <= val("SWING_RIDE_STOP_POWER_EPS") and not pumping else 0.0
			player.position = seat
			player.height_offset = height
			if elapsed >= val("SWING_RIDE_MIN_RIDE_SEC") and stop_elapsed >= val("SWING_RIDE_STOP_HOLD_SEC"):
				var landing: Vector2 = player.position if game._walkable(player.position) else dry_bank
				_dismount(landing)
		State.JUMP:
			anim = "jump"
			var t := clampf(elapsed / jump_length, 0.0, 1.0)
			player.position = from.lerp(to, t)
			player.ground_jump = jump_height * (1.0 - t) + 34.0 * sin(t * PI)
			if t >= 1.0:
				landed_jump = true
				game.play_sfx("item_place")
				state = State.DONE
		State.DISMOUNT:
			anim = "walk"
			var t := smoothstep(0.0, 1.0, elapsed / 0.32)
			player.position = from.lerp(to, t)
			player.height_offset = lerpf(dismount_height, base_height, t)
			power = move_toward(power, 0.0, dt * 3.5)
			if t >= 1.0:
				state = State.DONE
	player.refresh_height()
	player.select_animation(anim)
	player.draw_frame(int(clock * 8.0))

func caption() -> String:
	if state == State.JUMP:
		return "점프!"
	if state != State.RIDE:
		return ""
	if press_at >= 0.0:
		return "앞쪽 정점에서 떼기!"
	if jump_ready():
		return "지금 눌러서 유지!"
	return "빠르게 눌러 그네 흔들기"

func set_projection(skew: float, tilt: float) -> void:
	if not is_equal_approx(projection_skew, skew) or not is_equal_approx(projection_tilt, tilt):
		projection_skew = skew
		projection_tilt = tilt
		queue_redraw()

# Like the original renderer, project the ground point first, then lift
# vertically on screen. At rest both endpoints project from the same ground
# point, so only real forward/back depth can change their horizontal offset.
func lifted_point(ground: Vector2, height: float) -> Vector2:
	return ground + FieldArt.visual_lift(height, projection_tilt, projection_skew)

func _draw() -> void:
	if cfg.is_empty():
		return
	var seat_top := lifted_point(seat, seat_height)
	var pole_top := lifted_point(anchor, val("SWING_A_HEIGHT"))
	var rope_gap := clampf(float(cfg.get("SWING_ROPE_HALF_GAP_PX", 10.0)), 2.0, 40.0)
	for x: float in [-rope_gap, rope_gap]:
		var dx := Vector2(x, 0)
		draw_line(pole_top + dx, seat_top + dx, Color.RED, 2.0)
	var pose := 1 if depth_unit >= val("SWING_POSE_THRESH_FORWARD") else 2 if depth_unit <= -val("SWING_POSE_THRESH_BACK") else 0
	var size := Legacy.vec(cfg["SWING_SPRITE_SIZE"], Vector2(36, 25))
	if poses[pose] != null:
		# Keep the rigid seat art upright, pinned to the same endpoint as its ropes.
		var basis := FieldArt.sprite_basis(projection_tilt, projection_skew, size.x, 1.0, 1.0)
		basis.origin = seat_top
		draw_set_transform_matrix(basis)
		draw_texture_rect(poses[pose], Rect2(-size * 0.5, size), false)
		draw_set_transform_matrix(Transform2D.IDENTITY)
	if state == State.RIDE and power >= val("SWING_JUMP_POWER_THRESH") and (absf(depth_ratio) >= val("SWING_JUMP_ARROW_SHOW_PEAK_FRAC") or press_at >= 0.0):
		var p := anchor + Vector2(val("SWING_JUMP_ARROW_OFFSET_X_PX"), -40)
		if not arrows.is_empty():
			var tex := arrows[int(clock * 10.0) % arrows.size()]
			var factor := val("SWING_JUMP_ARROW_HEIGHT_PX") / float(tex.get_height())
			var dim := tex.get_size() * factor
			draw_texture_rect(tex, Rect2(p - dim * 0.5, dim), false)
		else:
			draw_colored_polygon(PackedVector2Array([p + Vector2(-6,-4), p + Vector2(6,-4), p + Vector2(0,7)]), Color.YELLOW)

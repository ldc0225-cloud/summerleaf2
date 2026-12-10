extends RefCounted
## State and physics for one rider; input only chooses a lane.
const Track := preload("res://runtime/race_path.gd")
enum Pose { CRAWL, SLIDE, FROZEN }
var path: Track
var cfg: Dictionary
var s := 0.0
var speed := 0.0
var lane := 0.0
var lane_target := 0
var lane_push_lock := 0.0
var lane_push_guard := 0.0
var lap := 0
var laps_to_finish := 3
var finish_time := -1.0
var world := Vector2.ZERO
var heading := 0.0
var npc_speed_mul := 1.0
var weather_mul := 1.0
var boost_mul := 1.0
var boost_time := 0.0
var slip_mul := 1.0
var frozen_time := 0.0
var trail_time := 0.0
var bump_time := 0.0
var bump_mul := 1.0
var slip_time := 0.0
var yellow_trail := false
var phase := Pose.CRAWL
var frame := 0
var frame_clock := 0.0
var frame_count := 8
var anim_fps := 0.0
var slide_time := 0.0

func setup(track: Track, options: Dictionary, start: float, start_lane: int, laps: int) -> void:
	path = track
	cfg = options
	s = path.wrap_s(start)
	lane_target = clampi(start_lane, -1, 1)
	lane = lane_target
	laps_to_finish = maxi(1, laps)
	_update_world()

func step(dt: float, time: float, racing := true, celebration := false) -> void:
	if path == null or (finish_time >= 0.0 and not celebration):
		return
	dt = clampf(dt, 0.0, 0.10)
	lane_push_lock = maxf(0.0, lane_push_lock - dt)
	lane_push_guard = maxf(0.0, lane_push_guard - dt)
	lane = lerpf(lane, lane_target, 1.0 - exp(-maxf(0.0, _n("lane_lerp", 4.2)) * dt))
	if frozen_time > 0.0:
		frozen_time = maxf(0.0, frozen_time - dt)
		speed = 0.0
		phase = Pose.FROZEN
		slide_time = 0.0
		anim_fps = 0.0
		_update_world()
		return
	trail_time = maxf(0.0, trail_time - dt)
	bump_time = maxf(0.0, bump_time - dt)
	boost_time = maxf(0.0, boost_time - dt)
	if boost_time == 0.0:
		boost_mul = 1.0
	var turn := path.lookahead_turn(s, _n("corner_lookahead_px", 90.0))
	var limit := speed_cap()
	var slip := slip_mul > 1.01
	var minimum := _n("min_corner_speed", 50.0) * clampf(_speed_modifier(), 0.15, 1.0)
	var target := maxf(minimum, minf(limit, limit / maxf(0.01, 1.0 + turn * _n("corner_brake", 1.4)))) if racing else 0.0
	_update_pose(target, dt)
	if speed < target and phase == Pose.CRAWL:
		if frame >= mini(int(_n("inchworm_coast_frames", 4)), frame_count):
			var accel := _n("accel", 80.0) + (_n("slipstream_accel_bonus", 18.0) if slip else 0.0)
			speed = minf(target, speed + accel * maxf(0.1, _n("inchworm_thrust_accel_mul", 2.0)) * dt)
	elif speed >= target:
		speed = maxf(target, speed - _n("brake", 40.0) * dt)
	var previous := s
	s = path.wrap_s(s + speed * dt)
	if path.closed and racing and finish_time < 0.0 and path.length > 1.0 and previous > path.length * 0.75 and s < path.length * 0.25:
		lap += 1
		if lap >= laps_to_finish:
			finish_time = time
	_update_world()

func request_lane(direction: int, other_riders: Array) -> bool:
	var want := clampi(lane_target + signi(direction), -1, 1)
	return want != lane_target and try_lane(want, other_riders)

func try_lane(want: int, other_riders: Array) -> bool:
	if finish_time >= 0.0 or lane_push_lock > 0.0 or want < -1 or want > 1:
		return false
	if want == lane_target:
		return true
	if not lane_blockers(want, other_riders).is_empty():
		return false
	lane_target = want
	return true

func lane_blockers(want: int, other_riders: Array) -> Array:
	var occupied: Array = []
	var separation := maxf(8.0, _n("lane_occupy_s", 40.0))
	for other in other_riders:
		if other == self or other.finish_time >= 0.0:
			continue
		if absf(other.lane - want) > 0.45 and absf(other.lane_target - want) > 0.45:
			continue
		var distance := absf(other.s - s)
		if path.closed:
			distance = minf(distance, path.length - distance)
		if distance < separation:
			occupied.append(other)
	return occupied

func _update_pose(target: float, dt: float) -> void:
	var band := maxf(0.0, _n("inchworm_drive_band", 1.0))
	var accelerating := speed < target - band
	var braking := speed > target + band
	var fps := _n("inchworm_fps_at_max", 14.0) * clampf(speed / maxf(1.0, _n("max_speed", 200.0)), 0.0, 1.0)
	if speed <= _n("inchworm_speed_eps", 1.0):
		phase = Pose.CRAWL if accelerating else Pose.FROZEN
		slide_time = 0.0
		anim_fps = maxf(0.5, _n("inchworm_launch_fps", 5.0)) if accelerating else 0.0
	elif accelerating:
		phase = Pose.CRAWL
		slide_time = 0.0
		anim_fps = fps
	elif phase == Pose.FROZEN:
		anim_fps = 0.0
	elif braking or phase == Pose.SLIDE:
		slide_time = (slide_time if phase == Pose.SLIDE else 0.0) + dt
		phase = Pose.FROZEN if slide_time >= _n("inchworm_slide_freeze_sec", 1.0) else Pose.SLIDE
		anim_fps = fps if phase == Pose.SLIDE else 0.0
	else:
		anim_fps = fps
		slide_time = 0.0
	frame_clock += maxf(0.0, anim_fps) * dt
	var frames_elapsed := floori(frame_clock)
	if frames_elapsed > 0:
		frame = (frame + frames_elapsed) % maxi(1, frame_count)
		frame_clock -= frames_elapsed

func speed_cap() -> float:
	return _n("max_speed", 200.0) * maxf(0.15, _speed_modifier()) * maxf(0.2, weather_mul) * npc_speed_mul * maxf(1.0, slip_mul)

func _speed_modifier() -> float:
	return minf(boost_mul, bump_mul) if bump_time > 0.0 else boost_mul

func refresh_position() -> void:
	_update_world()

func _update_world() -> void:
	var sample := path.sample(s)
	heading = sample.z
	world = Vector2(sample.x, sample.y) + Vector2(-sin(heading), cos(heading)) * lane * _n("lane_width", 30.0)

func _n(key: String, fallback: float) -> float:
	return float(cfg.get(key, fallback))

extends RefCounted
## Race clock, countdown and finish state shared by time trial and later opponents.
const Track := preload("res://runtime/race_path.gd")
const Rider := preload("res://runtime/race_drive.gd")
enum State { COUNTDOWN, RACING, CEREMONY, RESULTS }
var state := State.COUNTDOWN
var config: Dictionary
var path := Track.new()
var riders: Array[Rider] = []
var winner := -1
var countdown := 0.0
var elapsed := 0.0
var finish_left := 0.0
var course := ""
var laps := 1
var ids: Array[String] = []

func configure(map_id: String, cfg: Dictionary, selected: Array[String], laps_requested: int) -> bool:
	if cfg.is_empty() or cfg.get("path", []).size() < 2 or selected.is_empty() or selected.size() > 3:
		return false
	course = map_id
	config = cfg
	ids = selected.duplicate()
	laps = maxi(1, laps_requested)
	path.build(cfg["path"], bool(cfg.get("closed", true)), float(cfg.get("curve_tension", 0.0)), int(cfg.get("curve_samples_per_seg", 20)))
	if not path.closed or path.length <= 1.0:
		return false
	riders.clear()
	elapsed = 0.0
	winner = -1
	state = State.COUNTDOWN
	for i in ids.size():
		var rider := Rider.new()
		var lane := int([0, -1, 1][i])
		rider.setup(path, cfg, float(cfg.get("start_s", 0.0)), lane, laps)
		riders.append(rider)
	countdown = maxf(0.0, float(cfg.get("countdown_sec", 3.0)))
	return true

func tick(dt: float) -> void:
	if riders.is_empty():
		return
	var interval := clampf(dt, 0.0, 0.1)
	match state:
		State.COUNTDOWN:
			countdown -= interval
			if countdown <= 0.000001:
				countdown = 0.0
				state = State.RACING
		State.RACING:
			elapsed += interval
			for rider in riders:
				rider.step(interval, elapsed)
			for i: int in ([1, 0, 2] if riders.size() == 3 else range(riders.size())):
				if riders[i].finish_time >= 0.0:
					winner = i
					state = State.CEREMONY
					finish_left = maxf(1.0, float(config.get("ceremony_sec", 5.0)))
					break
		State.CEREMONY:
			for rider in riders:
				rider.step(interval, elapsed, true, true)
			finish_left -= interval
			if finish_left <= 0.0:
				state = State.RESULTS

func steer(direction: int) -> bool:
	return state == State.RACING and not riders.is_empty() and riders[0].request_lane(direction, riders)

func record() -> Dictionary:
	if winner != 0 or ids.size() != 1:
		return {}
	var time := maxf(0.0, riders[0].finish_time)
	return {"mode": "record", "map_id": course, "char": ids[0], "laps": laps, "time_sec": snappedf(time, 0.001),
		"time_str": "%d:%05.2f" % [floori(time / 60.0), fposmod(time, 60.0)]}

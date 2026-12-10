extends SceneTree
const Session := preload("res://runtime/race_session.gd")
const Legacy := preload("res://runtime/legacy_data.gd")
const CIRCUIT := "bg_circurt01"
var n := 0
var errors: Array[String] = []
var data := Legacy.new()

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, label: String) -> void:
	n += 1
	if not ok:
		errors.append(label)
		push_error(label)

func at(rider, along: float, lane: int) -> void:
	rider.s = along
	rider.lane = lane
	rider.lane_target = lane
	rider.speed = 80.0
	rider.refresh_position()

func fresh(grade := "easy") -> Session:
	var cfg := data.racing_config(CIRCUIT)
	cfg["items"] = [{"s": 440.0, "lane":"B", "type":"speed"},
		{"s": 440.0, "lane":"A", "type":"slow"}, {"s": 440.0, "lane":"C", "type":"slow"}]
	cfg["weather"] = {"enabled": false}
	var session := Session.new()
	need(session.configure(CIRCUIT, cfg, ["summer_k", "dani_k", "yuha_k"], 3, data.racing_settings, grade, 22), "authored race config plus deterministic item fixtures")
	session.state = Session.State.RACING
	at(session.riders[0], 370.0, -1)
	at(session.riders[1], 372.0, 0)
	at(session.riders[2], 570.0, 1)
	return session

func run() -> void:
	need(data.boot("--source-tree" in OS.get_cmdline_user_args()), "loads repository/pack data")
	var race := fresh()
	var ex := race.extras
	for hits in range(1, 4):
		need(not race.steer(1) and ex.player_push_taps == hits, "ordinary input blocked until attempt %d" % hits)
		ex._tick_push(0.24)
	need(race.steer(1) and race.riders[0].lane_target == 0 and race.riders[1].lane_target == 1, "fourth tap pushes A to B and B to C")
	need(race.riders[0].lane == -1.0 and race.riders[1].lane == 0.0 and race.riders[1].speed == 80.0, "push doesn't teleport, brake or knock out either racer")
	need(not race.steer(-1) and race.riders[1].lane_push_guard > 1.0 and not ex.flashes.is_empty(), "brief settle, grace, and push cue")
	for i in 30:
		race.riders[0].step(1.0 / 60.0, 0.0)
		race.riders[1].step(1.0 / 60.0, 0.0)
	need(race.riders[0].lane > -0.2 and race.riders[1].lane > 0.8 and race.riders[0].lane_push_lock <= 0.0, "smooth parallel slide with controls restored")
	race = fresh()
	ex = race.extras
	for j in 3:
		race.steer(1)
	need(ex.player_push_taps == 3, "charge builds on same racer and side")
	at(race.riders[2], 376.0, 1)
	need(not race.steer(1) and ex.player_push_taps == 0 and race.riders[1].lane_target == 0 and race.riders[2].lane_target == 1, "no push if third racer blocks exit")
	at(race.riders[2], 570.0, 1)
	race.steer(1)
	ex._tick_push(1.30)
	need(not race.steer(1) and ex.player_push_taps == 1, "expired streak cannot push on next tap")
	race.steer(-1)
	need(ex.player_push_taps == 0 and ex.push_notice_left == 0.0, "opposite direction clears pressure and stale UI")
	at(race.riders[1], 412.0, 0)
	need(race.steer(1) and race.riders[0].lane_target == 0 and race.riders[1].lane_target == 0, "open side moves on one press")
	at(race.riders[0], 370.0, 1)
	at(race.riders[1], 372.0, 0)
	at(race.riders[2], 570.0, -1)
	for j in 4:
		race.steer(-1)
	need(race.riders[0].lane_target == 0 and race.riders[1].lane_target == -1, "mirror case C to B and B to A")
	race = fresh()
	ex = race.extras
	at(race.riders[0], 80.0, -1)
	at(race.riders[1], 83.0, 0)
	for j in 4:
		race.steer(1)
	need(race.riders[0].lane_target == -1, "safe starting area doesn't permit pushing")
	race = fresh()
	at(race.riders[0], 370.0, 0)
	at(race.riders[1], 372.0, 1)
	for j in 4:
		race.steer(1)
	need(race.riders[0].lane_target == 0 and race.riders[1].lane_target == 1, "never push past the track boundary")

	for grade in ["easy", "normal", "hard"]:
		race = fresh(grade)
		ex = race.extras
		at(race.riders[0], 370.0, 0)
		at(race.riders[1], 369.0, -1)
		ex.difficulty = ex.difficulty.duplicate()
		ex.difficulty["ai_react_chance"] = 1.0
		if grade == "hard":
			need(float(ex.difficulty.get("ai_lane_push_chance", 0.0)) > 0.0, "hard difficulty enables the timed attempt")
			ex.difficulty["ai_lane_push_chance"] = 1.0
		ex._choose_lane(race.riders[1])
		if grade != "hard":
			need(ex.ai_push_rider == null, "no AI shove at " + grade)
			continue
		need(ex.ai_push_rider == race.riders[1] and ex.push_notice_left > 0.0, "AI warns before moving toward the contested good item")
		ex._tick_push(0.42)
		need(race.riders[0].lane_target == 0 and race.riders[1].lane_target == -1, "player has time to react")
		ex.items[0]["taken"] = true
		ex._tick_push(0.42)
		need(race.riders[0].lane_target == 0 and ex.ai_push_rider == null, "AI stops if the desired item is gone")
		ex.items[0]["taken"] = false
		ex._tick_push(3.01)
		ex._choose_lane(race.riders[1])
		need(race.steer(1), "player can move to the open lane before shove")
		ex._tick_push(0.81)
		need(race.riders[1].lane_target == -1 and ex.ai_push_rider == null, "escape cancels the shove")
		at(race.riders[0], 370.0, 0)
		ex._tick_push(3.01)
		ex._choose_lane(race.riders[1])
		ex._tick_push(0.81)
		need(race.riders[0].lane_target == 1 and race.riders[1].lane_target == 0 and ex.ai_push_gap_left > 0.0, "hard AI uses same safe move and can't chain")
	print("RACE_LANE_PUSH checks=", n, " failures=", errors)
	quit(0 if errors.is_empty() else 1)

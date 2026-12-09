extends SceneTree
const Track := preload("res://runtime/race_path.gd")
const Drive := preload("res://runtime/race_drive.gd")
const Legacy := preload("res://runtime/legacy_data.gd")
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func run() -> void:
	var data := Legacy.new()
	need(data.boot(OS.get_cmdline_user_args().has("--source-tree")), "reads circuit data")
	var cfg: Dictionary = data.maps["bg_circurt01"]["racing"]
	var path := Track.new()
	path.build(cfg["path"], true, cfg.get("curve_tension", 0.0), cfg.get("curve_samples_per_seg", 20))
	var rider := Drive.new()
	var other := Drive.new()
	rider.setup(path, cfg, 0.0, 0, 1)
	other.setup(path, cfg, path.length - 12.0, -1, 1)
	need(not rider.request_lane(-1, [rider, other]), "blocks occupied lane even across starting line")
	need(rider.request_lane(1, [rider, other]) and rider.lane_target == 1, "moves one lane")
	need(not rider.request_lane(1, [rider, other]), "cannot move past third lane")
	for i in 30:
		rider.step(1.0 / 60.0, float(i) / 60.0)
	need(rider.speed == 0.0 and rider.phase == Drive.Pose.CRAWL and rider.frame < 4, "launch winds up through original coast frames")
	need(rider.lane > 0.0 and rider.lane < 1.0, "lane shift eases instead of teleporting")
	var finish := -1.0
	for i in range(30, 3600):
		rider.step(1.0 / 60.0, float(i) / 60.0)
		if rider.finish_time >= 0.0:
			finish = rider.finish_time
			break
	need(rider.lap == 1 and finish > 5.0 and finish < 60.0 and rider.speed > 0.0, "moves under its own power and completes the original circuit")
	need(rider.world.distance_to(path.lane_point(rider.s, rider.lane, float(cfg.get("lane_width", 30.0)))) < 0.001, "stays on the authored path and lane")
	var s := rider.s
	rider.step(0.1, finish + 1.0)
	need(rider.s == s, "finishing time stays pinned unless in ceremony")
	rider.step(0.1, finish + 1.0, true, true)
	need(rider.s != s and rider.finish_time == finish, "celebration continues driving but preserves record time")
	rider.frozen_time = 0.3
	s = rider.s
	rider.step(0.1, finish + 1.1, true, true)
	need(rider.s == s and rider.speed == 0.0 and rider.phase == Drive.Pose.FROZEN, "freezing halts motion even while rider pose is updated")
	print("RACE_DRIVE checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

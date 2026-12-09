extends SceneTree
const Legacy := preload("res://runtime/legacy_data.gd")
const Session := preload("res://runtime/race_session.gd")
const Extras := preload("res://runtime/race_extras.gd")
const Rider := preload("res://runtime/race_drive.gd")
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures.append(label)
		push_error(label)

func at(rider: Rider, s: float, lane: int) -> void:
	rider.s = s
	rider.lane = lane
	rider.lane_target = lane
	rider.refresh_position()

func run() -> void:
	var data := Legacy.new()
	need(data.boot(OS.get_cmdline_user_args().has("--source-tree")), "loads original circuit")
	var cfg := data.racing_config("bg_circurt01")
	cfg.merge({
		"items": [{"s":20,"type":"speed"},{"s":300,"type":"speed"},{"s":500,"kind":"secret","consume":true},
			{"s":800,"kind":"roulette","lane":"A","inner_type":"slow","roulette_period_sec":0.60},
			{"s":1000,"kind":"summon","consume":true}],
		"weather":{"enabled":false}, "clean_zones":[[0,140]], "mystery_effect_weights":{"speed":1.0,"slow":0.0,"swap":0.0},
	}, true)
	var race := Session.new()
	need(race.configure("bg_circurt01", cfg, ["summer_k", "dani_k", "yuha_k"], 3, data.racing_settings, "easy", 100), "creates easy competition")
	var ex: Extras = race.extras
	var rider := race.riders[0]
	var one := race.riders[1]
	var two := race.riders[2]
	need(ex.items.size() == 4 and ex.is_clean(20.0) and is_equal_approx(one.npc_speed_mul, 0.9), "authored clean zone masks items and difficulty affects rival speed only")
	at(rider, 300, 0)
	rider.speed = 60
	ex.after_move(0.0)
	need(is_equal_approx(rider.speed, 87.0) and is_equal_approx(rider.boost_mul, 1.45) and ex.items[0]["taken"], "speed item applies immediately")
	ex.after_move(0.0)
	need(is_equal_approx(rider.speed, 87.0), "item never reapplies on same contact")
	ex.before_move(3.1)
	need(not ex.items[0]["taken"], "ordinary item respawns")
	at(rider, 500, 0)
	rider.boost_mul = 1.0
	ex.after_move(0.0)
	need(ex.items[1]["taken"] and not ex.secret.is_empty() and rider.boost_mul == 1.0, "secret rolls before applying its effect")
	ex.before_move(1.3)
	need(is_equal_approx(rider.boost_mul, 1.45) and ex.secret["applied"], "secret applies once when settled")
	var before := int(ex.items[2]["lane"])
	ex.before_move(0.21)
	need(int(ex.items[2]["lane"]) != before and ex.items[1]["taken"], "roulette advances lane and consumed secret stays gone")
	at(rider, 800, int(ex.items[2]["lane"]))
	ex.after_move(0.0)
	need(is_equal_approx(rider.boost_mul, 0.55), "roulette applies registered inner slow effect")
	at(rider, 1000, 0)
	ex.after_move(0.0)
	need(ex.items.size() == 5 and ex.items[-1]["consume"] and not ex.is_clean(ex.items[-1]["s"]) and not ex.flashes.is_empty(),
		"summoning adds a one-shot item outside clean zones and shows a flash")
	at(rider, 750, 1)
	at(one, 792, 0)
	at(two, 910, -1)
	ex._apply(rider, "swap")
	need(rider.s == 792 and rider.lane == 0 and one.s == 750 and one.lane == 1, "swap exchanges nearest rival position and lane")
	at(rider, 180, 0)
	rider.lap = 1
	ex.zones.assign([
		{"kind":"rain","lap":1,"start":160.0,"end":250.0,"slow":0.75,"struck":[]},
		{"kind":"lightning","lap":1,"start":160.0,"end":250.0,"chance":1.0,"freeze":1.2,"struck":[]},
	])
	ex._weather()
	need(is_equal_approx(rider.weather_mul, 0.75) and is_equal_approx(rider.frozen_time, 1.2), "second-lap rain and lightning affect rider on entry")
	rider.frozen_time = 0.0
	ex._weather()
	need(rider.frozen_time == 0.0, "same lightning zone cannot strike same rider twice")
	rider.s = 55.0
	ex._weather()
	need(rider.weather_mul == 1.0, "weather has no effect in authored clean zone")
	rider.lap = 0
	rider.boost_mul = 1.0
	one.weather_mul = 1.0
	at(rider, 702, 0)
	at(one, 748, 0)
	at(two, 600, 1)
	rider.speed = 130.0
	one.speed = one.speed_cap()
	ex._update_draft(0.5)
	need(rider.slip_mul == 1.0 and one.yellow_trail, "yellow trail activates near top speed; half a second isn't enough")
	ex._update_draft(0.51)
	need(is_equal_approx(rider.slip_mul, 1.2), "drafting for one second gives original boost")
	at(rider, 739, 0)
	var front := one.speed
	ex._update_draft(0.016)
	need(one.speed > front and rider.speed < 130.0 and rider.bump_time > 0.0, "rear contact slows back and pushes front")
	var initially := one.lane_target
	ex.items.clear()
	ex.difficulty = {"ai_react_chance":1.0,"ai_look_ahead_s":150.0}
	at(one, 1200, 0)
	at(two, 900, -1)
	at(rider, 950, 0)
	ex._add_item({"s":1290,"lane":"C","type":"speed"})
	ex._choose_lane(one)
	need(one.lane_target == 1 and one.lane_target != initially, "rival notices and chooses beneficial free lane")
	print("RACE_EXTRAS checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

extends RefCounted
## Author-authored track items, rival decisions, weather and drafting.
const Rider := preload("res://runtime/race_drive.gd")
const Track := preload("res://runtime/race_path.gd")
var path: Track
var cfg: Dictionary
var settings: Dictionary
var difficulty: Dictionary
var riders: Array[Rider]
var clean: Array[Vector2] = []
var items: Array[Dictionary] = []
var zones: Array[Dictionary] = []
var flashes: Array[Dictionary] = []
var ai_times: Array[float] = []
var rng := RandomNumberGenerator.new()
var secret: Dictionary = {}
var message := ""
var message_time := 0.0
var active_weather := ""

func configure(track: Track, spec: Dictionary, rules: Dictionary, racers: Array[Rider], laps: int, grade := "normal") -> void:
	path = track
	cfg = spec
	settings = rules
	riders = racers
	difficulty = settings.get("difficulty", {}).get(grade, {})
	for i in riders.size():
		ai_times.append(rng.randf_range(0.8, 2.2))
		if i > 0:
			riders[i].npc_speed_mul = float(difficulty.get("npc_speed_mul", 1.0))
	for row in cfg.get("clean_zones", []):
		if row is Array and row.size() >= 2:
			clean.append(Vector2(minf(row[0], row[1]), maxf(row[0], row[1])))
	for row in cfg.get("items", []):
		if row is Dictionary:
			_add_item(row)
	if items.is_empty() and cfg.get("item_random_enabled", false):
		var count := clampi(int(cfg.get("item_random_count", 6)), 0, 40)
		for i in count:
			for _try in 12:
				var at := path.wrap_s((i + 0.5) / count * path.length + rng.randf_range(-0.03, 0.03) * path.length)
				if at < 40.0:
					at = rng.randf_range(40.0, 70.0)
				if _add_item({"s": at, "lane": ["A", "B", "C"][rng.randi_range(0, 2)], "type": _mystery()}):
					break
	_make_weather(laps)

func _add_item(row: Dictionary) -> bool:
	var at := float(row.get("s", 0.0))
	if is_clean(at):
		return false
	var kind := str(row.get("kind", "normal"))
	var type := str(row.get("type", row.get("item", "speed")))
	var inner := str(row.get("inner_type", type))
	var art_type := str({"secret": "secret", "roulette": "roulette_pad", "summon": "summon_pad"}.get(kind, type))
	var info := _item_types(type)
	var art := _item_types(art_type)
	var lane := clampi(["A", "B", "C"].find(str(row.get("lane", "B")).to_upper()) - 1, -1, 1)
	if str(row.get("lane", "B")).to_upper() not in ["A", "B", "C"]:
		lane = 0
	var raw: Variant = row.get("consume", false)
	var consume := bool(raw) if not raw is String else str(raw).to_lower() in ["1", "true", "yes", "on"]
	items.append({"s": at, "lane": lane, "type": type, "inner": inner, "kind": kind, "taken": false,
		"strength": float(row.get("strength", info.get("strength", 1.0))),
		"duration": float(row.get("duration_sec", info.get("duration_sec", 2.0))),
		"asset": str(row.get("asset", art.get("asset", "item_racing001"))), "color": art.get("placeholder_color", [180, 180, 200]),
		"consume": consume, "respawn": 0.0, "touching": [], "roulette": 0.0,
		"period": clampf(float(row.get("roulette_period_sec", row.get("roulette_period", cfg.get("roulette_lane_period_sec", 0.55)))), 0.2, 3.0)})
	return true

func _item_types(id: String) -> Dictionary:
	var defs: Dictionary = settings.get("item_types", {})
	return defs.get(id, defs.get("speed", {}))

func _mystery() -> String:
	var pool: Array = settings.get("mystery_pool", ["speed", "slow", "swap"])
	if pool.is_empty():
		return "speed"
	var weights: Dictionary = cfg.get("mystery_effect_weights", {})
	if weights.is_empty():
		weights = settings.get("mystery_weights", {})
	var probabilities := PackedFloat32Array()
	for type: String in pool:
		probabilities.append(maxf(0.0, float(weights.get(type, 0.12 if type == "swap" else 1.0))))
	var total := 0.0
	for w in probabilities:
		total += w
	if total <= 0.000000001:
		return str(pool[0])
	var choice := rng.rand_weighted(probabilities)
	return str(pool[maxi(choice, 0)])

func is_clean(at: float) -> bool:
	var s := path.wrap_s(at)
	for range_s in clean:
		if range_s.x <= s and s <= range_s.y:
			return true
	return false

func ahead(from: float, to: float) -> float:
	return fposmod(to - from, path.length) if path.closed else to - from

func distance(first: float, second: float) -> float:
	return minf(ahead(first, second), ahead(second, first)) if path.closed else absf(first - second)

func position_of(row: Dictionary) -> Vector2:
	return path.lane_point(float(row["s"]), float(row["lane"]), _n("lane_width", 30.0))

func _make_weather(laps: int) -> void:
	var weather: Dictionary = cfg.get("weather", {})
	if not bool(weather.get("enabled", true)) or path.length < 120.0:
		return
	for lap in laps:
		for kind in ["rain", "lightning"]:
			var details: Dictionary = weather.get(kind, {})
			if rng.randf() >= float(details.get("chance_per_lap", 0.0)):
				continue
			var size_range: Array = details.get("zone_len_s", [80.0, 140.0])
			if size_range.size() < 2:
				continue
			var span := minf(path.length - 100.0, rng.randf_range(maxf(20.0, size_range[0]), maxf(size_range[0], size_range[1])))
			var start := rng.randf_range(60.0, maxf(61.0, path.length - span - 40.0))
			var intersects := false
			for clear in clean:
				if start + span >= clear.x and start <= clear.y:
					intersects = true
					break
			if not intersects:
				zones.append({"kind": kind, "lap": lap, "start": start, "end": start + span,
					"slow": float(details.get("slow_mul", 0.72)), "chance": float(details.get("strike_chance", 1.0)),
					"freeze": float(details.get("freeze_sec", 1.15)), "struck": [], "flash": 0.0})

func before_move(dt: float) -> void:
	message_time = maxf(0.0, message_time - dt)
	active_weather = ""
	for row in items:
		if row["taken"]:
			if not row["consume"]:
				row["respawn"] -= dt
				if row["respawn"] <= 0.0:
					row["taken"] = false
					row["touching"] = []
		elif row["kind"] == "roulette":
			row["roulette"] += dt
			var step := float(row["period"]) / 3.0
			while row["roulette"] >= step:
				row["roulette"] -= step
				row["lane"] = posmod(int(row["lane"]) + 2, 3) - 1
	if not secret.is_empty():
		secret["time"] -= dt
		if secret["time"] <= 0.0:
			if not secret["applied"]:
				_apply(secret["rider"], secret["type"])
				secret["applied"] = true
				secret["time"] = secret["hold"]
			else:
				secret.clear()
	for i in range(flashes.size() - 1, -1, -1):
		flashes[i]["time"] -= dt
		if flashes[i]["time"] <= 0.0:
			flashes.remove_at(i)
	_weather()
	for i in range(1, riders.size()):
		if riders[i].finish_time >= 0.0:
			continue
		ai_times[i] -= dt
		if ai_times[i] <= 0.0:
			var lo := maxf(0.12, float(difficulty.get("ai_lane_min", 1.1)))
			ai_times[i] = rng.randf_range(lo, maxf(lo, float(difficulty.get("ai_lane_max", 2.4))))
			_choose_lane(riders[i])

func _weather() -> void:
	for i in riders.size():
		var rider := riders[i]
		rider.weather_mul = 1.0
		if rider.finish_time >= 0.0 or is_clean(rider.s):
			continue
		for zone in zones:
			if rider.lap != zone["lap"] or rider.s < zone["start"] or rider.s > zone["end"]:
				continue
			if zone["kind"] == "rain":
				rider.weather_mul = float(zone["slow"])
				if i == 0:
					active_weather = "rain"
			elif rider.frozen_time <= 0.0 and not zone["struck"].has(i):
				zone["struck"].append(i)
				if rng.randf() < float(zone["chance"]):
					_freeze(rider, float(zone["freeze"]))
					flash(rider.world, Color("#f6e468"), 0.65)
					if i == 0:
						announce("번개!", 1.2)

func after_move(dt: float) -> void:
	_update_draft(dt)
	var radius := pow(maxf(4.0, _n("item_pick_radius", 18.0)), 2)
	# A summoning pad appends a new item; it can be picked up from the next physics tick only.
	var count := items.size()
	for index in count:
		var row := items[index]
		if row["taken"] or is_clean(row["s"]):
			continue
		var center := position_of(row)
		var touching: Array[int] = []
		for i in riders.size():
			var rider := riders[i]
			if rider.finish_time >= 0.0 or is_clean(rider.s) or absf(rider.lane - float(row["lane"])) > 0.55 or rider.world.distance_squared_to(center) > radius:
				continue
			touching.append(i)
			if not row["touching"].has(i) and _pickup(rider, row):
				row["taken"] = true
				row["respawn"] = 0.0 if row["consume"] else maxf(0.1, _n("item_respawn_sec", 3.0))
				break
		row["touching"] = [] if row["taken"] else touching

func _pickup(rider: Rider, row: Dictionary) -> bool:
	match str(row["kind"]):
		"secret":
			if not secret.is_empty() and not secret["applied"]:
				return false
			var duration := maxf(0.7, _n("secret_spin_sec", 1.35))
			var hold := clampf(duration * 0.30, 0.28, 0.55)
			secret = {"rider": rider, "time": maxf(0.4, duration - hold), "hold": hold, "type": _mystery(), "applied": false}
			if rider == riders[0]:
				announce("??? 상자!", duration + 0.4)
		"summon":
			_summon(float(row["s"]))
		"roulette":
			_apply(rider, row["inner"])
		_:
			_apply(rider, row["type"], row["strength"], row["duration"])
	return true

func _summon(origin: float) -> void:
	for _i in 24:
		var at := rng.randf_range(50.0, maxf(51.0, path.length - 50.0))
		if distance(at, origin) < 45.0:
			continue
		if _add_item({"s": at, "lane": ["A", "B", "C"][rng.randi_range(0, 2)], "type": _mystery(), "consume": true}):
			flash(position_of(items[-1]), Color("#f4ca62"), _n("summon_flash_sec", 1.6))
			announce("아이템 소환!", 1.2)
			return

func _apply(rider: Rider, type: String, strength := -1.0, duration := -1.0) -> void:
	if rider.finish_time >= 0.0:
		return
	var item := _item_types(type)
	if type == "freeze" or item.get("effect") == "freeze":
		_freeze(rider, duration if duration >= 0.0 else 1.0)
	elif item.get("effect") == "swap":
		var rival: Rider
		var nearest := INF
		for other in riders:
			if other != rider and other.finish_time < 0.0:
				var ds := distance(rider.s, other.s)
				if ds < nearest:
					nearest = ds
					rival = other
		if rival != null:
			var s := rider.s
			var lane := rider.lane
			var target := rider.lane_target
			rider.s = rival.s
			rider.lane = rival.lane
			rider.lane_target = rival.lane_target
			rival.s = s
			rival.lane = lane
			rival.lane_target = target
			for other: Rider in [rider, rival]:
				other.refresh_position()
				flash(other.world, Color("#e3b6ff"), _n("summon_flash_sec", 1.6))
	else:
		rider.boost_mul = strength if strength >= 0.0 else float(item.get("strength", 1.0))
		rider.boost_time = maxf(0.05, duration if duration >= 0.0 else float(item.get("duration_sec", 2.0)))
		rider.speed = maxf(0.0, rider.speed * rider.boost_mul)
		if rider.boost_mul > 1.01:
			rider.trail_time = maxf(rider.trail_time, _n("speed_afterburner_sec", 1.1))
	if rider == riders[0]:
		announce(str(item.get("label", type)), 1.6)

func _freeze(rider: Rider, duration: float) -> void:
	rider.frozen_time = maxf(rider.frozen_time, duration)
	rider.speed = 0.0
	rider.anim_fps = 0.0
	rider.phase = Rider.Pose.FROZEN

func _choose_lane(rider: Rider) -> void:
	var scores := PackedFloat32Array([0.0, 0.0, 0.0])
	var current := rider.lane_target + 1
	scores[current] = 0.2
	var look := maxf(40.0, float(difficulty.get("ai_look_ahead_s", 150.0)))
	var signal_strength := 0.0
	for row in items:
		var ds := ahead(rider.s, float(row["s"]))
		if row["taken"] or ds < 4.0 or ds > look:
			continue
		var weight := 0.30 + 0.70 * (1.0 - ds / look)
		var type := str(row["inner"] if row["kind"] == "roulette" else row["type"])
		var strength := float(row["strength"])
		var value := 0.0
		if type == "swap":
			var to_player := ahead(rider.s, riders[0].s)
			value = 2.6 if to_player > 0.0 and to_player < path.length * 0.5 else -2.4
		elif row["kind"] == "normal" or row["kind"] == "roulette":
			if strength > 1.05:
				value = 1.4 + (strength - 1.0) * 2.0
			elif strength < 0.95:
				value = -1.4 - (1.0 - strength) * 2.0
		scores[int(row["lane"]) + 1] += value * weight
	for i in 3:
		signal_strength = maxf(signal_strength, absf(scores[i] - (0.2 if i == current else 0.0)))
	var lanes: Array[int] = [-1, 0, 1]
	if signal_strength > 0.08 and rng.randf() <= float(difficulty.get("ai_react_chance", 0.78)):
		lanes.sort_custom(func(a: int, b: int) -> bool: return scores[a+1] > scores[b+1])
		for lane in lanes:
			if rider.try_lane(lane, riders):
				break
	elif rng.randf() <= float(difficulty.get("ai_idle_lane_chance", 0.12)):
		var first := rng.randi_range(0, 2)
		for i in 3:
			var lane := lanes[(first + i) % 3]
			if lane != rider.lane_target and rider.try_lane(lane, riders):
				break

func _update_draft(dt: float) -> void:
	var lane_tol := _n("slipstream_lane_tol", 0.42)
	var follow_dist := maxf(_n("slipstream_follow_s", 72.0), _n("afterburner_len_slip", 72.0) * 0.95)
	var hold := maxf(0.2, _n("slipstream_hold_sec", 1.0))
	for rider in riders:
		if rider.finish_time >= 0.0:
			rider.yellow_trail = false
			continue
		var ratio := rider.speed / maxf(1.0, rider.speed_cap())
		var active := clampf(_n("slipstream_min_speed_frac", 0.90), 0.5, 0.99)
		var inactive := clampf(_n("afterburner_yellow_off_frac", 0.84), 0.4, active - 0.02)
		rider.yellow_trail = ratio >= active or (rider.yellow_trail and ratio >= inactive)
	for follower in riders:
		follower.slip_mul = 1.0
		if follower.finish_time >= 0.0:
			continue
		var drafting := false
		for leader in riders:
			if follower == leader or not leader.yellow_trail or absf(follower.lane - leader.lane) > lane_tol:
				continue
			var delta := ahead(follower.s, leader.s)
			if delta > 1.0 and delta <= follow_dist and delta < path.length * 0.5:
				drafting = true
				break
		follower.slip_time = minf(hold + 0.05, follower.slip_time + dt) if drafting else maxf(0.0, follower.slip_time - 1.25 * dt)
		if drafting and follower.slip_time >= hold:
			follower.slip_mul = clampf(_n("slipstream_boost_mul", 1.20), 1.0, 1.5)
	for i in riders.size():
		var a := riders[i]
		for j in range(i + 1, riders.size()):
			var b := riders[j]
			if a.finish_time >= 0.0 or b.finish_time >= 0.0 or absf(a.lane - b.lane) > lane_tol * 0.85:
				continue
			var delta := ahead(a.s, b.s)
			if distance(a.s, b.s) > _n("slipstream_bump_s", 22.0):
				continue
			var rear := a if delta > 0.0 and delta < path.length * 0.5 else b
			var front := b if rear == a else a
			if rear.bump_time > 0.05:
				continue
			var slow := _n("slipstream_bump_rear_slow", 0.45)
			front.speed = minf(front.speed_cap() * 1.5, front.speed * _n("slipstream_bump_front_boost", 1.35) + 12.0)
			rear.speed *= slow
			rear.bump_time = _n("slipstream_bump_slow_sec", 1.4)
			rear.bump_mul = slow
			flash((rear.world + front.world) * 0.5, Color("#ff643c"), _n("bump_hit_sec", 0.28))
			if rear == riders[0]:
				announce("추돌!", 0.9)

func announce(text: String, time: float) -> void:
	message = text
	message_time = time

func flash(at: Vector2, color: Color, duration: float) -> void:
	flashes.append({"at": at, "color": color, "time": duration, "duration": duration})

func _n(key: String, fallback: float) -> float:
	return float(cfg.get(key, fallback))

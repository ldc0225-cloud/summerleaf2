extends RefCounted
## Original baseball geometry/scoring, independent of presentation and match modes.
const Legacy := preload("res://runtime/legacy_data.gd")
enum Terrain { INFIELD, HOME_RUN, FENCE, FOUL }
enum Swing { NORMAL, SWEET, POWER, POP_FOUL }

const ZONE_STYLE := {
	"bbzone_x2": [80.0, 48.0, Color8(255, 220, 60, 100)],
	"bbzone_half": [72.0, 44.0, Color8(120, 200, 255, 95)],
	"bbzone_bonus": [88.0, 52.0, Color8(100, 255, 140, 100)],
	"bbzone_penalty": [88.0, 52.0, Color8(255, 110, 110, 100)],
	"bbzone_safe": [76.0, 46.0, Color8(200, 200, 200, 85)],
}
var field: Dictionary
var mask: Image
var zones: Array[Dictionary] = []
var diff_prefix := "difficulty_normal_"
var plate: Vector2
var tee: Vector2
var tee_height := 16.0
var camera: Vector2
var fence_rgb: Vector3i
var fence_tol: int
var white_min: int
var blue_min: int
var chroma_max: int
var radius: int

func configure(data, map_id: String, difficulty := "normal") -> bool:
	var row: Dictionary = data.maps.get(map_id, {})
	if row.is_empty() or data.baseball_defaults.is_empty() or not row.get("baseball") is Dictionary:
		return false
	var cfg: Dictionary = data.baseball_defaults.duplicate(true)
	for key in ["bg_img", "mask_img"]:
		if row.has(key):
			cfg[key] = row[key]
	for key in row["baseball"]:
		if not str(key).begins_with("_"):
			cfg[key] = row["baseball"][key]
	var source: Image = data.mask("images/bg/" + str(cfg["mask_img"]))
	var background: Texture2D = data.texture("images/bg/" + str(cfg["bg_img"]))
	if source == null or background == null:
		return false
	apply_field(cfg, source, Vector2i(background.get_size()), difficulty)
	# The original uses the first placed ball1 as its launch/rest origin;
	# the baseball fields only supply defaults for maps without the prop.
	for ball: Dictionary in row.get("objects", []):
		if str(ball.get("name", "")) == "ball1":
			tee = Legacy.vec(ball.get("pos"), tee)
			var height := _setting(ball.get("height"), 0.0)
			if height > 0.0:
				tee_height = height
			break
	for obj: Dictionary in row.get("objects", []):
		var name := str(obj.get("name", ""))
		var definition: Dictionary = data.objects.get(name, {})
		var spec := create_zone(name, definition, obj)
		if spec.is_empty():
			continue
		if spec["render"] in ["sprite", "image", "png"]:
			var art := definition.duplicate()
			art.merge(obj, true)
			var frames: Array[Texture2D] = data.object_frames(art)
			if not frames.is_empty():
				var dim := Vector2i(frames[0].get_size())
				var foot := Vector2i((spec["foot"] as Vector2).round())
				spec["rect"] = Rect2i(Vector2i(foot.x - (dim.x >> 1), foot.y - dim.y), dim)
				spec["texture"] = frames[0]
				spec["area"] = maxi(1, dim.x * dim.y)
		zones.append(spec)
	return true

func apply_field(values: Dictionary, source: Image, bg_size: Vector2i, difficulty := "normal") -> void:
	field = values
	mask = source
	zones.clear()
	if mask != null and bg_size.x > 0 and bg_size.y > 0 and mask.get_size() != bg_size:
		mask = mask.duplicate()
		mask.resize(bg_size.x, bg_size.y, Image.INTERPOLATE_BILINEAR)
	diff_prefix = "difficulty_%s_" % (difficulty if difficulty in ["easy", "normal", "hard"] else "normal")
	plate = Legacy.vec(field.get("plate"), Vector2(154, 423))
	tee = Legacy.vec(field.get("tee"), plate + Vector2(18, -8))
	tee_height = maxf(0.0, num("tee_height", 16.0))
	camera = Legacy.vec(field.get("cam_fixed"), Vector2(220, 500))
	var fence: Array = field.get("mask_fence_color", [255, 255, 0])
	fence_rgb = Vector3i(int(fence[0]), int(fence[1]), int(fence[2])) if fence.size() >= 3 else Vector3i(255, 255, 0)
	fence_tol = maxi(8, int(field.get("mask_fence_color_tol", 48)))
	white_min = int(field.get("mask_infield_white_min", 200))
	blue_min = int(field.get("home_run_mask_blue_min", 170))
	chroma_max = int(field.get("home_run_mask_chroma_max", 130))
	radius = maxi(0, int(field.get("mask_landing_sample_radius_px", 6)))

func num(key: String, fallback: float = 0.0) -> float:
	var raw: Variant = field.get(key, fallback)
	return float(raw) if raw is int or raw is float or (raw is String and raw.is_valid_float()) else fallback

func _setting(raw: Variant, fallback: float) -> float:
	return float(raw) if raw is int or raw is float or (raw is String and raw.is_valid_float()) else fallback

func create_zone(name: String, definition: Dictionary, instance: Dictionary) -> Dictionary:
	var spec: Dictionary = definition.get("baseball_zone", {}).duplicate()
	spec.merge(instance.get("baseball_zone", {}), true)
	if spec.is_empty() and not name.begins_with("bbzone_"):
		return {}
	var mode := str(spec.get("mode", "mul")).strip_edges().to_lower()
	if mode not in ["mul", "add_px", "add_m", "set_foul", "foul"]:
		return {}
	var style: Array = ZONE_STYLE.get(name, [72.0, 44.0, Color8(255, 230, 80, 95)])
	var rx := maxf(4.0, _setting(spec.get("radius_x"), style[0]))
	var ry := maxf(3.0, _setting(spec.get("radius_y"), style[1]))
	var foot := Legacy.vec(instance.get("pos"))
	var color: Color = style[2]
	var rgba: Variant = spec.get("color")
	if rgba is Array and rgba.size() >= 3:
		color = Color8(int(rgba[0]), int(rgba[1]), int(rgba[2]), int(rgba[3]) if rgba.size() > 3 else 100)
	return {"mode": mode, "value": _setting(spec.get("value"), 1.0), "label": str(spec.get("label", "")).strip_edges(),
		"render": str(spec.get("render", "ellipse")).strip_edges().to_lower(), "foot": foot, "center": foot - Vector2(0, ry),
		"radii": Vector2(rx, ry), "color": color, "layer": int(instance.get("layer", definition.get("layer", 0))),
		"area": maxi(1, int(2.0 * rx) * int(ry))}

func zone_at(at: Vector2) -> Dictionary:
	var selected: Dictionary = {}
	for zone in zones:
		var seen: bool
		if zone.has("rect"):
			seen = Rect2(zone["rect"]).has_point(at)
		else:
			var scaled: Vector2 = (at - zone["center"]) / zone["radii"]
			seen = scaled.length_squared() <= 1.0
		if seen and (selected.is_empty() or zone["layer"] > selected["layer"]
			or (zone["layer"] == selected["layer"] and zone["area"] < selected["area"])):
			selected = zone
	return selected

func apply_zone(at: Vector2, carry: float, foul: bool) -> Dictionary:
	var zone := zone_at(at)
	var out := {"carry_px": carry, "is_foul": foul, "label": ""}
	if zone.is_empty():
		return out
	var label: String = zone["label"]
	var value: float = zone["value"]
	out["label"] = label
	if foul:
		return out
	if zone["mode"] in ["set_foul", "foul"]:
		return {"carry_px": 0.0, "is_foul": true, "label": label if not label.is_empty() else "파울 구역"}
	var result := maxf(0.0, carry)
	match zone["mode"]:
		"mul":
			result *= value
			if label.is_empty() and not is_equal_approx(value, 1.0):
				label = "×" + str(value)
		"add_m":
			result += value * maxf(0.1, num("px_per_meter", 7.2))
			if label.is_empty():
				label = ("+" if value >= 0.0 else "") + ("%.0fm" % value)
		"add_px":
			result += value
			if label.is_empty():
				label = ("+" if value >= 0.0 else "") + ("%.0fpx" % value)
	return {"carry_px": maxf(0, result), "is_foul": false, "label": label}

func pixel_type(color: Color) -> Terrain:
	var r := color.r8
	var g := color.g8
	var b := color.b8
	if absi(r - fence_rgb.x) <= fence_tol and absi(g - fence_rgb.y) <= fence_tol and absi(b - fence_rgb.z) <= fence_tol:
		return Terrain.FENCE
	if b >= blue_min and r <= chroma_max and g <= chroma_max and b > r + 30 and b > g + 30:
		return Terrain.HOME_RUN
	if r >= white_min and g >= white_min and b >= white_min:
		return Terrain.INFIELD
	return Terrain.FOUL

static func nearest_even(value: float) -> int:
	# Pygame author's mask lookup uses Python's round (ties to even).
	var down := floori(value)
	return down + (down & 1) if value - down == 0.5 else roundi(value)

func classify(point: Vector2) -> Terrain:
	if mask == null:
		return Terrain.INFIELD
	var cell := Vector2i(nearest_even(point.x), nearest_even(point.y))
	var limit := Rect2i(Vector2i.ZERO, mask.get_size())
	if not limit.has_point(cell):
		return Terrain.FOUL
	var main := pixel_type(mask.get_pixelv(cell))
	if main != Terrain.FOUL or radius <= 0:
		return main
	var totals := [0, 0, 0, 0]
	for y in range(maxi(0, cell.y - radius), mini(limit.end.y, cell.y + radius + 1)):
		for x in range(maxi(0, cell.x - radius), mini(limit.end.x, cell.x + radius + 1)):
			var delta := Vector2i(x, y) - cell
			if delta.length_squared() <= radius * radius:
				totals[pixel_type(mask.get_pixel(x, y))] += 1
	var minimum := maxi(4, int(radius * radius * 0.28))
	if totals[Terrain.INFIELD] >= minimum:
		return Terrain.INFIELD
	if totals[Terrain.FENCE] >= minimum:
		return Terrain.FENCE
	return Terrain.HOME_RUN if totals[Terrain.HOME_RUN] >= minimum and totals[Terrain.INFIELD] == 0 else Terrain.FOUL

func flight(start: Vector2, angle_deg: float, raw_carry: float, peak: float) -> Dictionary:
	var carry := maxf(0.0, raw_carry)
	var direction := Vector2.from_angle(deg_to_rad(angle_deg))
	var end := start + direction * carry
	var kind := classify(end)
	var landing := {"carry_px": carry, "land_xy": end, "is_foul": kind == Terrain.FOUL, "fence_hit": false,
		"is_home_run": kind == Terrain.HOME_RUN, "ground_angle_deg": angle_deg}
	if mask == null or carry <= 0.001:
		landing["fence_hit"] = kind == Terrain.FENCE
		return landing
	var step := maxf(2.0, num("fence_trace_step_px", 4.0))
	var seen := classify(start) == Terrain.INFIELD
	var fence_distance := -1.0
	var last_infield := 0.0
	var distance := step
	while distance <= carry + 0.001:
		var terrain := classify(start + direction * distance)
		if terrain == Terrain.INFIELD:
			seen = true
			last_infield = distance
		elif terrain in [Terrain.FENCE, Terrain.HOME_RUN] and seen and fence_distance < 0.0:
			fence_distance = distance
		distance += step
	var f := fence_distance / carry
	var hit := false
	if kind == Terrain.FENCE:
		hit = seen or fence_distance >= 0.0
	elif kind == Terrain.FOUL:
		hit = seen and fence_distance >= 0.0
	elif kind == Terrain.HOME_RUN:
		hit = seen and fence_distance >= 0.0 and 4.0 * peak * f * (1.0 - f) < num("fence_clear_height_px", 18.0)
	else:
		hit = seen and fence_distance >= 0.0 and fence_distance < carry - 0.001 and 4.0 * peak * f * (1.0 - f) < num("fence_clear_height_px", 18.0)
	if not hit:
		return landing
	var contact := fence_distance if fence_distance >= 0.0 else last_infield
	contact = maxf(8.0, contact if contact > 0.001 else carry)
	var backtrack := maxf(0.0, contact - step)
	while backtrack > 0.001 and classify(start + direction * backtrack) != Terrain.INFIELD:
		backtrack -= step
	var effective := backtrack if backtrack > 0.001 else maxf(8.0, contact - step * 2.0)
	return {"carry_px": contact, "land_xy": start + direction * effective, "is_foul": false, "fence_hit": true,
		"is_home_run": false, "ground_angle_deg": angle_deg + 180.0}

func sweet_width() -> float:
	return clampf(num("pwr_sweet_spot_half_width", 0.05) * num(diff_prefix + "sweet_width_mul", 1.0), 0.0, 0.25)

func power_width() -> float:
	return clampf(num("pwr_power_sweet_spot_half_width", 0.025) * num(diff_prefix + "power_sweet_width_mul", 1.0), 0.0, sweet_width())

func trap_width() -> float:
	return clampf(num("pwr_trap_half_width_new", 0.02) * num(diff_prefix + "trap_width_mul", 1.0), 0.005, 0.2)

func swing_type(marker: float) -> Swing:
	var diff := absf(clampf(marker, 0.0, 1.0) - 0.5)
	if diff <= power_width():
		return Swing.POWER
	if diff <= sweet_width():
		return Swing.SWEET
	if diff <= sweet_width() + trap_width():
		return Swing.POP_FOUL
	return Swing.NORMAL

func locked_swing(angle: float, marker: float, rng: RandomNumberGenerator) -> Dictionary:
	var kind := swing_type(marker)
	var power := 1.0 - absf(clampf(marker, 0.0, 1.0) - 0.5) * 2.0
	var max_carry := num("max_carry_px", 720.0)
	if kind == Swing.POP_FOUL:
		return _pop_foul(power, rng)
	var carry := max_carry * power * num("carry_distance_mul", 1.3)
	if kind in [Swing.POWER, Swing.SWEET]:
		carry *= num("pwr_power_sweet_spot_bonus_mul", 1.2) if kind == Swing.POWER else num("pwr_sweet_spot_bonus_mul", 1.1)
	return _swing_flight(angle, power, carry, kind, rng)

func _pop_foul(power: float, rng: RandomNumberGenerator) -> Dictionary:
	var spread_deg := num("pop_foul_angle_spread_deg", 12.0)
	var foul_angle := num("pop_foul_angle_deg", 180.0) + rng.randf_range(-spread_deg, spread_deg)
	var foul_carry := maxf(8.0, num("pop_foul_carry_px", 58.0))
	var end := tee + Vector2.from_angle(deg_to_rad(foul_angle)) * foul_carry
	var foul_height := clampf(num("pop_foul_height_px", 36.0), 14.0, 48.0)
	var override := num("pop_foul_flight_dur_sec")
	var secs := maxf(0.45, override) if override > 0.0 else clampf(0.56 + foul_carry / 125.0 + sqrt(foul_height) / 28.0, 0.78, 1.18)
	return {"kind": Swing.POP_FOUL, "power": power, "peak": foul_height, "seconds": secs / maxf(0.05, num("ball_motion_speed_mul", 0.9)),
		"carry_px": foul_carry, "land_xy": end, "is_foul": true, "fence_hit": false, "is_home_run": false,
		"ground_angle_deg": foul_angle}

func _swing_flight(angle: float, power: float, carry: float, kind: Swing, rng: RandomNumberGenerator, direction_foul := false) -> Dictionary:
	var max_carry := maxf(80.0, num("max_carry_px", 720.0))
	var half := maxf(1.0, num("fan_half_deg", 32.0))
	var scatter := half * (clampf(num("swing_dir_spread_ratio", 0.10), 0.0, 0.5)
		+ clampf(num("swing_dir_spread_pwr_ratio", 0.02), 0.0, 0.25) * minf(1.0, absf(power - 0.5) * 2.0))
	var peak := clampf((36.0 + carry * 0.18) * num("flight_height_mul", 1.5), 24.0, 270.0)
	var actual := angle + (rng.randf_range(-scatter, scatter) if not direction_foul and scatter > 0.000001 else 0.0)
	var plan := flight(tee, actual, carry, peak)
	if direction_foul:
		plan = {"carry_px": carry, "land_xy": tee + Vector2.from_angle(deg_to_rad(actual)) * carry,
			"is_foul": true, "is_home_run": false, "fence_hit": false, "ground_angle_deg": actual}
	plan["kind"] = kind
	plan["peak"] = peak
	plan["power"] = power
	plan["seconds"] = clampf(0.7 + float(plan["carry_px"]) / maxf(80.0, max_carry) * 1.6, 0.9, 2.8) / maxf(0.05, num("ball_motion_speed_mul", 0.9))
	return plan

func npc_swing(rng: RandomNumberGenerator) -> Dictionary:
	const DEFAULTS := {
		"difficulty_easy_": [0.14, 0.20, 0.24, 0.18, 0.14, 0.10],
		"difficulty_normal_": [0.08, 0.10, 0.12, 0.22, 0.30, 0.18],
		"difficulty_hard_": [0.04, 0.06, 0.08, 0.20, 0.36, 0.26],
	}
	const BANDS := [Vector2.ZERO, Vector2(0.0, 0.20), Vector2(0.21, 0.40),
		Vector2(0.41, 0.60), Vector2(0.61, 0.80), Vector2(0.81, 1.0)]
	var defaults: Array = DEFAULTS.get(diff_prefix, DEFAULTS["difficulty_normal_"])
	var raw: Variant = field.get(diff_prefix + "npc_band_weights", defaults)
	var weights := PackedFloat32Array()
	var total := 0.0
	for i in 6:
		var w := maxf(0.0, _setting(raw[i], 0.0)) if raw is Array and raw.size() >= 6 else float(defaults[i])
		weights.append(w)
		total += w
	if total <= 0.000000001:
		weights = PackedFloat32Array(defaults)
		total = 1.0
	var roll := rng.randf() * total
	var band := 5
	for i in weights.size():
		roll -= weights[i]
		if roll <= 0.0 and weights[i] > 0.0:
			band = i
			break
	var fan := maxf(8.0, num("fan_half_deg", 37.0))
	if band == 0:
		if rng.randf() < 0.55:
			return _pop_foul(0.2, rng)
		var direction := 1.0 if rng.randf() < 0.5 else -1.0
		return _swing_flight(direction * rng.randf_range(fan * 0.92, fan * 1.15), rng.randf_range(0.25, 0.55),
			num("foul_carry_px", 20.0), Swing.NORMAL, rng, true)
	var range_band: Vector2 = BANDS[band]
	var frac := clampf(rng.randfn((range_band.x + range_band.y) * 0.5, (range_band.y - range_band.x) * 0.22),
		range_band.x, range_band.y)
	var dir := clampf(rng.randfn(0.0, fan * (0.65 - 0.45 * frac) * 0.55), -fan * 0.95, fan * 0.95)
	return _swing_flight(dir, maxf(0.15, frac), maxf(80.0, num("max_carry_px", 720.0)) * frac,
		Swing.POWER if band == 5 and frac >= 0.88 else Swing.NORMAL, rng)

static func compare_scores(a: float, b: float) -> int:
	return 1 if a > b else -1 if b > a else 0

static func batch_winner(first_hr: int, first_m: float, second_hr: int, second_m: float) -> int:
	return compare_scores(first_hr, second_hr) if first_hr != second_hr else compare_scores(first_m, second_m)

func score(plan: Dictionary, resting_position: Vector2, physical_carry: float) -> Dictionary:
	if plan["is_foul"]:
		return {"meters": 0.0, "carry_px": 0.0, "is_foul": true, "is_home_run": false, "label": ""}
	var adjusted := apply_zone(resting_position, physical_carry, false) if physical_carry > 0.0 else {"carry_px": 0.0, "is_foul": false, "label": ""}
	var foul: bool = adjusted["is_foul"]
	var carry: float = adjusted["carry_px"]
	return {"meters": 0.0 if foul else carry / maxf(0.1, num("px_per_meter", 7.2)), "carry_px": 0.0 if foul else carry,
		"is_foul": foul, "is_home_run": not foul and (bool(plan["is_home_run"]) or classify(plan["land_xy"]) == Terrain.HOME_RUN),
		"label": adjusted["label"]}

func top_three_meters(carries: Array) -> float:
	var valid: Array[float] = []
	for value: float in carries:
		if value > 0.0:
			valid.append(value)
	valid.sort()
	var distance := 0.0
	for index in range(maxi(0, valid.size() - 3), valid.size()):
		distance += valid[index]
	return distance / maxf(0.1, num("px_per_meter", 7.2))

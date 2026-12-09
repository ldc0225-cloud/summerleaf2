extends SceneTree
const Rules := preload("res://runtime/baseball_rules.gd")
const Data := preload("res://runtime/legacy_data.gd")
const T := Rules.Terrain
const S := Rules.Swing
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(test: bool, name: String) -> void:
	checks += 1
	if not test:
		failures.append(name)
		push_error(name)

func run() -> void:
	var data := Data.new()
	need(data.boot(OS.get_cmdline_user_args().has("--source-tree")), "loads original edited data")
	var rules := Rules.new()
	need(rules.configure(data, "bg_baseball1"), "combines stadium, object definitions and shared settings")
	if rules.field.is_empty():
		quit(1)
		return
	need(rules.plate == Vector2(154, 423) and rules.tee == Vector2(166, 422) and is_equal_approx(rules.tee_height, 16.0), "ball1 overrides the configured tee just as in the original activity")
	need(rules.num("swings") == 5 and rules.num("fan_half_deg") == 22.0 and rules.num("pwr_sweep_hz") == 1.2, "real stadium overrides retained")
	need(rules.zones.size() == 7 and rules.zone_at(Vector2(640, 248))["label"] == "×2", "all seven real zones; authored ellipses anchored at the foot")
	need(rules.zone_at(Vector2(640, 330)).is_empty(), "point outside ellipse is not a zone")
	need(is_equal_approx(float(rules.apply_zone(Vector2(640,248), 300, false)["carry_px"]), 600.0), "double zone doubles exactly")
	need(is_equal_approx(float(rules.apply_zone(Vector2(720,568), 300, false)["carry_px"]), 890.0), "50 meter bonus respects map unit scale")
	need(rules.apply_zone(Vector2(960,408), 300, false)["carry_px"] == 0.0, "penalty cannot make distance negative")
	need(rules.apply_zone(Vector2(640,248), 300, true)["is_foul"], "a score zone never fixes a foul")
	need(is_equal_approx(rules.top_three_meters([118.0, 236.0, 0.0, 354.0, 27.0]), 60.0), "only the longest three valid hits count")
	need(rules.swing_type(0.5) == S.POWER and rules.swing_type(0.56) == S.SWEET and rules.swing_type(0.61) == S.POP_FOUL and rules.swing_type(0.25) == S.NORMAL, "author's four gauge bands")
	var rng := RandomNumberGenerator.new()
	rng.seed = 314
	var pop := rules.locked_swing(0.0, 0.61, rng)
	need(pop["is_foul"] and pop["land_xy"].x < rules.tee.x and pop["seconds"] > 0.0, "trap launches a short foul backwards")
	need(rules.score(pop, Vector2(640,248), 123.0)["meters"] == 0.0, "pop foul scores zero")
	if OS.has_environment("JJANG_GODOT_REQUIRE_PACK"):
		need(data.root == "res://content", "reads packed stadium and defaults")
	# Reference shots run through the Python game’s landing routine with the
	# original stadium mask (including its transparent foul pixels).
	var boundary := rules.flight(rules.tee, 51.30988892613526, 578.5450529362049, 9.738021053592227)
	need(boundary["is_foul"], "packed mask retains a foul outside the fair field")
	var stadium_homer := rules.flight(rules.tee, -17.41214279745008, 1063.237343161357, 118.41689868656096)
	need(stadium_homer["is_home_run"] and stadium_homer["land_xy"].distance_to(Vector2(1180.5165448465507, 103.83364708781971)) < 0.001,
		"placed tee produces the original home-run landing")
	var stadium_fence := rules.flight(rules.tee, 21.788849110995585, 1183.258478924337, 58.94698960093663)
	need(stadium_fence["fence_hit"] and stadium_fence["carry_px"] == 892.0 and
		stadium_fence["land_xy"].distance_to(Vector2(990.5595793054341, 751.614168651236)) < 0.001,
		"placed tee produces the original fence contact and landing")
	var mask := Image.create(96, 32, false, Image.FORMAT_RGBA8)
	mask.fill(Color(0, 0, 0, 0))
	mask.fill_rect(Rect2i(0, 1, 44, 30), Color.WHITE)
	mask.fill_rect(Rect2i(44, 1, 4, 30), Color.YELLOW)
	mask.fill_rect(Rect2i(48, 1, 32, 30), Color.BLUE)
	var cfg := data.baseball_defaults.duplicate()
	cfg["mask_landing_sample_radius_px"] = 2
	cfg["tee"] = [8.0, 18.0]
	cfg["tee_height"] = 13.0
	rules.apply_field(cfg, mask, mask.get_size(), "easy")
	need(rules.tee == Data.vec(cfg["tee"]) and is_equal_approx(rules.tee_height, float(cfg["tee_height"])),
		"maps without a placed ball use the configured tee")
	need(rules.classify(Vector2(10, 18)) == T.INFIELD and rules.classify(Vector2(45,18)) == T.FENCE and rules.classify(Vector2(58,18)) == T.HOME_RUN, "author's white/yellow/blue mask colors")
	need(rules.classify(Vector2(-1,18)) == T.FOUL and rules.classify(Vector2(90,18)) == T.FOUL, "transparent and off-map ground is foul")
	mask.set_pixel(10, 18, Color.BLACK)
	need(rules.classify(Vector2(10.5, 18)) == T.INFIELD and Rules.nearest_even(10.5) == 10 and Rules.nearest_even(11.5) == 12, "anti-alias neighborhood and Pygame half-pixel rounding")
	var hit := rules.flight(Vector2(8,18), 0.0, 52.0, 6.0)
	need(hit["fence_hit"] and not hit["is_home_run"] and hit["land_xy"] == Vector2(40,18) and hit["ground_angle_deg"] == 180.0, "low ball hits fence and rebounds to playable ground")
	var homer := rules.flight(Vector2(8,18), 0.0, 52.0, 160.0)
	need(not homer["fence_hit"] and homer["is_home_run"] and homer["land_xy"] == Vector2(60,18), "high ball over the fence is a home run")
	need(rules.flight(Vector2(8,18), -90, 40, 20)["is_foul"], "a ball outside the fair wedge stays foul")
	need(rules.classify(Vector2(43,18)) == T.INFIELD, "primary fair pixels never get changed by a neighboring fence")
	var small := {"pos": [24,24], "layer": 1, "baseball_zone": {"mode": "set_foul", "radius_x": 8, "radius_y": 4}}
	var large := {"pos": [24,26], "layer": 1, "baseball_zone": {"mode": "mul", "radius_x": 12, "radius_y": 6}}
	rules.zones = [rules.create_zone("bbzone_safe", {}, large), rules.create_zone("bbzone_safe", {}, small)]
	need(rules.apply_zone(Vector2(24,20), 100, false)["is_foul"], "smaller of same-layer overlaps wins")
	rules.zones[0]["layer"] = 2
	need(not rules.apply_zone(Vector2(24,20), 100, false)["is_foul"], "higher layer overrides the smaller zone")
	need(rules.sweet_width() > float(cfg["pwr_sweet_spot_half_width"]), "easy gauge widens the sweet spot")
	print("BASEBALL_RULES checks=", checks, " failures=", failures)
	quit(0 if failures.is_empty() else 1)

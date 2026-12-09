extends SceneTree
const Track := preload("res://runtime/race_path.gd")
const Legacy := preload("res://runtime/legacy_data.gd")
# Golden data sampled from Pygame activities/racing.py RacePath for each authored track.
const REFERENCE := {
	"bg_town": {
		"len": 1401.968280844905,
		"samples": [
			[-0.2, 34.577657612033, 77.157205742547, 2.257051942048, 0.145535622445, 0.121537655009],
			[0, 64.0, 336.0, 0.517322944898, 0.0, 0.122506230374],
			[0.019, 87.883777460765, 347.681533683456, 0.394816714523, 0.088171429994, 0.066636318567],
			[0.173, 301.546368232472, 368.762950783861, -0.043301576453, 0.030614997912, 0.054008181426],
			[0.451, 482.578999112484, 112.670425879613, -1.94000691574, 0.097963342771, 0.174582847696],
			[0.735, 115.930699664176, 40.74122479021, 2.959828374907, 0.052843800022, 0.184442323687],
			[0.961, 30.187983393987, 293.75230771703, 1.15037898904, 0.089295094085, 0.164267464954],
			[1.181, 312.736582186334, 368.021478864104, -0.073916574365, 0.0, 0.06871892935],
		],
		"near": [
			[115, 281, 32.365702466135],
			[411, 419, 337.385066493935],
			[767, 510, 421.855481046599],
			[901, 700, 411.44069923525],
		],
	},
	"bg_circurt01": {
		"len": 3005.836355935862,
		"samples": [
			[-0.2, 377.803649419547, 994.265605454441, 0.916730446496, 0.03142642043, 0.026305427861],
			[0, 912.0, 1184.0, -0.321965807036, 0.014056369289, 0.027402423123],
			[0.019, 965.556028581112, 1164.198178528279, -0.385520247369, 0.021283411245, 0.065747930232],
			[0.173, 1274.734571278131, 847.690007130048, -1.334174361873, 0.000627781709, 0.045929745081],
			[0.451, 797.564114089469, 275.788750345812, 3.082390622004, 0.025678249043, 0.037180288829],
			[0.735, 312.312948176947, 814.914312626973, 1.560687457861, 0.016920506085, 0.098032156732],
			[0.961, 795.851027484014, 1185.875231060327, -0.020741611837, 0.009092412937, 0.471951323859],
			[1.181, 1280.338840132862, 824.305592553947, -1.353817241633, 0.029781943461, 0.188103064966],
		],
		"near": [
			[115, 281, 1820.341226984662],
			[411, 419, 1786.139679482725],
			[767, 510, 1423.306480835895],
			[901, 700, 933.411540320242],
		],
	},
	"bg_circurt02": {
		"len": 3273.410701554880,
		"samples": [
			[-0.2, 335.638422093512, 725.272376789083, 1.639268793916, 0.018676595298, 0.029628823431],
			[0, 768.0, 1024.0, 0.002298012404, 0.0, 0.003754905907],
			[0.019, 830.193149430021, 1024.412086421952, 0.010823452913, 0.001333692302, 0.000767302795],
			[0.173, 1201.802145236898, 857.50608034233, -1.159000324444, 0.280322335515, 0.352881489639],
			[0.451, 1119.286212444557, 420.795404460779, -1.810631002371, 0.175296310896, 0.631103451975],
			[0.735, 373.25667534382, 516.981676411476, 2.032514612438, 0.033596025319, 0.101747481418],
			[0.961, 640.33947719727, 1024.7384181077, -0.008065830869, 0.0, 0.001668763281],
			[1.181, 1215.268038981874, 835.284974179303, -1.303644335156, 0.146298527581, 0.349742789822],
		],
		"near": [
			[115, 281, 2351.1656979786],
			[411, 419, 2307.856575684465],
			[767, 510, 1163.002004788077],
			[901, 700, 1055.895877818913],
		],
	},
}
var checks := 0
var failed: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, note: String) -> void:
	checks += 1
	if not ok:
		failed.append(note)
		push_error(note)

func run() -> void:
	var legacy := Legacy.new()
	need(legacy.boot(OS.get_cmdline_user_args().has("--source-tree")), "loads authored tracks")
	for id in REFERENCE:
		var cfg: Dictionary = legacy.maps[id]["racing"]
		var track := Track.new()
		track.build(cfg["path"], cfg.get("closed", true), cfg.get("curve_tension", 0.0), cfg.get("curve_samples_per_seg", 20))
		var reference: Dictionary = REFERENCE[id]
		need(absf(track.length - reference["len"]) < 0.005, id + " loop length matches")
		for probe: Array in reference["samples"]:
			var s: float = probe[0] * float(reference["len"])
			var sample := track.sample(s)
			need(Vector2(sample.x, sample.y).distance_to(Vector2(probe[1], probe[2])) < 0.005, "%s position at %s" % [id, probe[0]])
			need(absf(angle_difference(sample.z, probe[3])) < 0.001, "%s heading at %s" % [id, probe[0]])
			need(absf(sample.w - probe[4]) < 0.001 and absf(track.lookahead_turn(s, 90.0) - probe[5]) < 0.001,
				"%s look-ahead at %s" % [id, probe[0]])
		for probe: Array in reference["near"]:
			need(absf(track.nearest_s(Vector2(probe[0], probe[1])) - probe[2]) < 0.005, "%s nearest on course %s" % [id, probe])
	var straight := Track.new()
	straight.build([[0, 0], [100, 0]], false)
	need(straight.sample(-5.0).x == 0.0 and straight.sample(150.0).x == 100.0, "open track clamps")
	need(straight.lane_point(50.0, -1.0, 20.0).is_equal_approx(Vector2(50, -20)), "first lane follows original normal")
	print("RACE_PATH checks=", checks, " failures=", failed)
	quit(0 if failed.is_empty() else 1)

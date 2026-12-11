extends SceneTree

const GameScene := preload("res://game.tscn")
const Fishing := preload("res://runtime/fishing.gd")
const Phase := Fishing.Phase
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(done: bool, label: String) -> void:
	checks += 1
	if not done:
		failures.append(label)
		push_error(label)

func run() -> void:
	var path := OS.get_environment("JJANG_GODOT_TEST_SAVE")
	if path.is_empty() or not path.get_file().begins_with("jjang-smoke-") or FileAccess.file_exists(path) or FileAccess.file_exists(path + ".prefs"):
		quit(3)
		return
	var game := GameScene.instantiate()
	root.add_child(game)
	game.vm.abort()
	game.startup_phase = 2
	game.session["gamestart"] = 2
	need(game.sfx.slots.size() == game.sfx.VOICES, "fixed-size voice pool")
	var pcm_bytes := 0
	for key: String in game.sfx.CUES:
		var stream: AudioStreamWAV = game.sfx.streams.get(key)
		need(is_instance_valid(stream), "WAV found: " + key)
		if stream != null:
			need(not stream.stereo and stream.mix_rate == 22050 and stream.loop_mode == AudioStreamWAV.LOOP_DISABLED, "short mono WAV format: " + key)
			pcm_bytes += stream.data.size()
	need(pcm_bytes < 250000, "total PCM budget")
	need(not game.sfx.play_cue("../outside"), "unregistered sounds are ignored")
	need(game.load_map("bg_jjangpu", [752, 2304]), "daycare loads")
	game.vm._push("smoke", {"steps": []})
	game.vm.prompt = "talk"
	game.action()
	need(game.sfx.recent.has("dialogue_next"), "manual dialogue advance plays")
	need(not game.sfx.play_cue("dialogue_next"), "rapid same-cue repeat suppressed")
	game.set_sfx_enabled(false)
	need(not game.sfx.play_cue("fish_bite") and not game.sfx.slots.any(func(p): return p.playing), "mute stops and blocks SFX")
	var prefs = JSON.parse_string(FileAccess.get_file_as_string(path + ".prefs"))
	need(prefs is Dictionary and prefs.get("sfx_enabled") == false and not game.music.stream_paused, "preference independent from music")
	game._load_save()
	need(not game.sfx.enabled, "mute survives reload")
	game.set_sfx_enabled(true)
	game.vm.abort()
	game.ui.options.visible = true
	game.ui.toggle_options()
	need(game.sfx.recent.has("ui_close"), "settings close only once")
	game.animation_step({"type": "ANIM_ONCE", "name": "splash01", "pos": [[880, 432], [880, 400], [880, 464]]})
	need(game.sfx.recent.has("splash"), "scripted multi-sprite splash cue")
	need(game.sfx.slots.filter(func(p): return p.stream == game.sfx.streams.get("splash")).size() == 1, "one voice for three splash sprites")
	need(game._start_fishing({"standalone": true}), "real fishing host starts")
	if is_instance_valid(game.fishing):
		var emitted: Array[String] = []
		game.fishing.sound_requested.connect(func(cue: String): emitted.append(cue))
		game.fishing._enter(Phase.CAST)
		game.fishing._enter(Phase.WAIT)
		game.fishing._enter(Phase.BITE)
		need(game.sfx.recent.has("fish_bite"), "real host routes the important bite cue")
		game.fishing._enter(Phase.REEL)
		game.fishing._enter(Phase.STRUGGLE)
		game.fishing._enter(Phase.WON)
		game.fishing.hooked = Fishing.Fish.new()
		game.fishing._enter(Phase.LOST)
		game.fishing._enter(Phase.SUMMARY)
		game.fishing.open_log()
		game.fishing.close_log()
		need(emitted == ["whoosh", "water_drop", "fish_bite", "fish_tug", "fish_tug", "fish_catch", "fish_escape", "game_finish"], "fishing phases emit distinct one-shot cues")
	need(game.sfx.slots.size() == 3, "rapid different sounds still use three voices")
	print("GAME_SFX checks=%d failures=%s" % [checks, failures])
	# Give the separate audio mixer time to release intentionally burst-played
	# streams before shutting down the whole process, even with --fixed-fps.
	var drain_at := Time.get_ticks_msec() + 160
	while Time.get_ticks_msec() < drain_at:
		await process_frame
	game.sfx.set_enabled(false)
	drain_at = Time.get_ticks_msec() + 100
	while Time.get_ticks_msec() < drain_at:
		await process_frame
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

extends SceneTree
const Game := preload("res://game.tscn")
var checks := 0
var failures: Array[String] = []

func _initialize() -> void:
	call_deferred("run")

func need(value: bool, label: String) -> void:
	checks += 1
	if not value:
		failures.append(label)
		push_error(label)

func run() -> void:
	var game = Game.instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	game.startup_phase = 2
	game.vm.abort()
	var full := OS.get_cmdline_user_args().has("--full-audio")
	var cues := ["demo_bgm", "cheongyo_08_mr", "cheongyo_05", "cheongyo_10", "cheongyo_01_mr"]
	for key in cues:
		need((game.data.audio(key) is AudioStream) == full, "audio packaging policy for " + key)
	game.load_map("bg_jjangpu", Vector2(664, 2160))
	if full:
		need(game.music_key == "cheongyo_08_mr" and game.music_loop, "original map default and loop")
		game.music_fx.custom_step(2.0)
		game.event_music({"music":"cheongyo_05", "volume":0.8, "loop":true, "queue":true, "fade_in":1.0}, "MUSIC_PLAY")
		need(game.music_pending_key == "cheongyo_05" and game.music_key == "cheongyo_08_mr", "a looping map song fades instead of blocking a queued story cue")
		game.music_fx.custom_step(0.36)
		need(game.music_key == "cheongyo_05", "the queued story cue starts after the outgoing fade")
		game._event_ended("__music_test", true)
		game.music_fx.custom_step(0.36)
		need(game.music_key == "cheongyo_08_mr", "temporary fairy cue restores the area theme")
		game.event_music({}, "MUSIC_END")
		need(game.music_key.is_empty() and not game.music.playing, "MUSIC_END stops immediately")
		game.event_music({"music":"cheongyo_10","persist":true,"loop":false}, "MUSIC_PLAY")
		game._event_ended("__music_test", true)
		need(game.music_key == "cheongyo_10" and not game.music_loop, "persistent cue survives event end")
		game.music_play({"music":"demo_bgm","loop":true,"queue":true})
		need(game.music_queued.get("music") == "demo_bgm", "non-looping track queues its replacement")
		game.music.stop()
		game.music.finished.emit()
		need(game.music_key == "demo_bgm" and game.music_queued.is_empty(), "cue advances at track completion")
		game.event_music({}, "MUSIC_PAUSE")
		need(game.music.stream_paused, "MUSIC_PAUSE works")
		game.event_music({}, "MUSIC_RESUME")
		need(not game.music.stream_paused, "MUSIC_RESUME works")
	else:
		game.event_music({"music":"cheongyo_05","loop":true}, "MUSIC_PLAY")
		game._event_ended("__music_test", true)
		need(game.music_key.is_empty() and not game.music.playing, "same event is safe in silent Lite build")
	print("MUSIC_CUES checks=", checks, " failures=", failures)
	game.music_stop({"fade_out": 0.0})
	game.music.stream = null
	# Let the audio server release the previous decoder before quitting.
	await create_timer(0.2).timeout
	game.queue_free()
	await process_frame
	quit(0 if failures.is_empty() else 1)

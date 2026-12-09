extends SceneTree
## Executed in a disposable checkout by test_editor_workflow.py.
func _initialize() -> void:
	call_deferred("probe")

func probe() -> void:
	var game = load("res://game.tscn").instantiate()
	root.add_child(game)
	game.set_physics_process(false)
	var good: bool = game.preview_mode and game.vm.active() and game.vm.top_id == "ev_flower1_talk" \
		and game.map_id == "bg_jjangpu" and game.player.position == Vector2(661, 2142) \
		and game.lookup("progress_flower1_1") == 1003 and game.lookup("progress_wateringcan") == 1002 \
		and game.saved_disk.is_empty() and not game.write_save()
	print("STUDIO_PREVIEW: ", "PASS" if good else "FAIL")
	game.queue_free()
	await process_frame
	quit(0 if good else 1)

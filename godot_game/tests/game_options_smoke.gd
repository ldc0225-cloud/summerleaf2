extends SceneTree
const UI := preload("res://runtime/game_ui.gd")
const Legacy := preload("res://runtime/legacy_data.gd")

class Host extends Node:
	var data := Legacy.new()
	var baseball: Node
	var demo_exiting := false
	var selection_pending := false
	var preview_mode := false
	var paused := false
	var startup_phase := 1
	var save_data := {"smooth": true}
	var restart_calls := 0
	var last_sound := ""

	func play_sfx(cue: String) -> void:
		last_sound = cue

	func set_sfx_enabled(enabled: bool) -> void:
		save_data["sfx_enabled"] = enabled

	func set_music_enabled(enabled: bool) -> void:
		save_data["music_enabled"] = enabled

	func set_display_present_mode(mode: String) -> void:
		save_data["display_present_mode"] = mode
		save_data["smooth"] = mode == "smooth"

	func restart_story() -> bool:
		restart_calls += 1
		return true

func _initialize() -> void:
	call_deferred("run")

func run() -> void:
	create_timer(3.0).timeout.connect(func(): quit(1))
	var host := Host.new()
	root.add_child(host)
	var ui := UI.new()
	host.add_child(ui)
	assert(host.data.boot(OS.get_cmdline_user_args().has("--source-tree")))
	ui.setup(host, host.data.font())
	ui.toggle_options()
	assert(ui.options.visible and host.paused and host.last_sound == "ui_select")
	await process_frame
	await process_frame
	assert(ui.options.position.y + ui.options.size.y <= 240.0)
	assert(ui.smooth_btn.button_pressed and ui.options_display.text == "화면: 부드럽게")
	ui.options_music.pressed.emit()
	assert(host.save_data["music_enabled"] == false and ui.options_music.text == "음악 켜기")
	ui.options_sfx.pressed.emit()
	assert(host.save_data["sfx_enabled"] == false and ui.options_sfx.text == "효과음 켜기")
	ui.options_sfx.pressed.emit()
	assert(host.save_data["sfx_enabled"] == true and ui.options_sfx.text == "효과음 끄기")
	ui.options_display.pressed.emit()
	assert(host.save_data["display_present_mode"] == "integer" and not ui.smooth_btn.button_pressed)
	ui.smooth_btn.button_pressed = true
	assert(host.save_data["display_present_mode"] == "smooth")
	ui.options_restart.pressed.emit()
	assert(ui.restart_panel.visible and not ui.options.visible and host.paused and host.restart_calls == 0)
	ui.restart_no.pressed.emit()
	assert(not ui.restart_panel.visible and ui.options.visible and host.paused and host.restart_calls == 0)
	ui.options_restart.pressed.emit()
	ui.toggle_options()
	assert(not ui.restart_panel.visible and ui.options.visible and host.restart_calls == 0)
	ui.options_restart.pressed.emit()
	ui.restart_yes.pressed.emit()
	assert(not ui.options.visible and not ui.restart_panel.visible and not host.paused and host.restart_calls == 1)
	ui.restart_yes.pressed.emit()
	assert(host.restart_calls == 1)
	host.preview_mode = true
	ui.toggle_options()
	assert(ui.options.visible and ui.options_restart.disabled)
	ui.options_restart.pressed.emit()
	assert(not ui.restart_panel.visible and host.restart_calls == 1)
	print("GAME_OPTIONS checks=16 failures=[]")
	host.queue_free()
	await process_frame
	quit()

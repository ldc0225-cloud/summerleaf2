extends Control
## All overlay and input controls live outside the low-resolution world texture.
var game
var ui_font: Font
var overlays: Dictionary = {}
var overlay_fonts: Dictionary = {}
const OverlayText := preload("res://runtime/overlay_text.gd")
var options_button: Button
var fade := ColorRect.new()
var fade_tween: Tween
var selector_cover := ColorRect.new()
var dialog := PanelContainer.new()
var copy := Label.new()
var yes := Button.new()
var no := Button.new()
var options := PanelContainer.new()
var smooth_btn := CheckButton.new()
var options_music: Button
var options_sfx: Button
var options_display: Button
var options_restart: Button
var restart_panel := PanelContainer.new()
var restart_yes: Button
var restart_no: Button
const DISPLAY_MODES := ["fit", "smooth", "integer"]
const DISPLAY_MODE_LABELS := ["화면: 일반", "화면: 부드럽게", "화면: 정수배"]
var record_button: Button
var copy_log_button: Button
var selector := PanelContainer.new()
var picture_back := ColorRect.new()
var picture_previous := TextureRect.new()
var picture_clip := Control.new()
var scene_picture := TextureRect.new()
var picture_phase := ""
var picture_elapsed := 0.0
var picture_seconds := 1.0
var picture_hold := 3.0
var picture_auto := true
var picture_locked := false
var picture_tapped := false
var picture_wipe := false
const PICTURE_MIN_HOLD := 1.0
var bubble_rows: Array[Dictionary] = []
var bubble_frames: Dictionary = {}
var bubble_elapsed := 0.0
const BUBBLE_TOKENS := {
	"...": 1, "…": 1, "dots": 1, "dot": 1,
	"!!!": 2, "!": 2, "exclaim": 2, "???": 3, "?": 3, "question": 3,
	"^^": 4, "^_^": 4, "happy": 4, "ㅠㅠ": 5, "ㅜㅜ": 5, "tt": 5, "sad": 5, "angry": 6, "`^'": 6,
}

var skip: Button
var tip := Label.new()
var toast_timer: Timer
var field_hints: Array[Dictionary] = []
var field_hint_layer := Node2D.new()
var field_hint_sprites: Array[Sprite2D] = []
var field_hint_frames: Dictionary = {}
var ready_for_input := false
var baseball_exit: Button
var baseball_caption: Label
var baseball_board := Label.new()
var baseball_world_board := preload("res://runtime/baseball_scoreboard.gd").new()
var baseball_hud := preload("res://runtime/baseball_hud.gd").new()
var baseball_menu := PanelContainer.new()
var baseball_menu_title := Label.new()
var baseball_choices: Array[Button] = []
var swing_exit: Button
var swing_caption: Label
var swing_guide := preload("res://runtime/swing_guide.gd").new()
var lotus_exit: Button
var bullfrog_exit: Button
var bullfrog_caption: Label
var fishing_exit: Button
var fishing_tip: Label
var fishing_success := Label.new()
var fishing_art := preload("res://runtime/fishing_presentation.gd").new()
var fishing_hud := preload("res://runtime/fishing_hud.gd").new()


func setup(target: Node, font: Font) -> void:
	game = target
	ui_font = font
	size = Vector2(320, 240)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var own_theme := Theme.new()
	own_theme.default_font = font
	own_theme.default_font_size = 12
	theme = own_theme
	picture_back.size = size
	picture_back.color = Color.BLACK
	picture_back.mouse_filter = Control.MOUSE_FILTER_IGNORE
	picture_back.z_index = 10
	add_child(picture_back)
	for frame in [picture_previous, scene_picture]:
		frame.size = size
		frame.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		frame.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		frame.mouse_filter = Control.MOUSE_FILTER_IGNORE
	picture_previous.z_index = 10
	add_child(picture_previous)
	picture_clip.size = size
	picture_clip.clip_contents = true
	picture_clip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	picture_clip.z_index = 10
	add_child(picture_clip)
	picture_clip.add_child(scene_picture)
	hide_picture()
	fade.size = size
	fade.color = Color(0, 0, 0, 0)
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fade.z_index = 12
	add_child(fade)
	selector_cover.size = size
	selector_cover.color = Color(0, 0, 0, 0)
	selector_cover.z_index = 60
	selector_cover.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(selector_cover)
	selector_cover.hide()
	tip.position = Vector2(8, 12)
	tip.size = Vector2(258, 25)
	tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tip.z_index = 16
	add_child(tip)
	toast_timer = Timer.new()
	toast_timer.one_shot = true
	toast_timer.timeout.connect(func() -> void: tip.text = "")
	add_child(toast_timer)
	options_button = _button("설정")
	options_button.position = Vector2(266, 6)
	options_button.size = Vector2(48, 26)
	options_button.z_index = 16
	options_button.pressed.connect(toggle_options)
	add_child(options_button)
	options_button.show()
	skip = _button("계속 ▶")
	skip.position = Vector2(242, 204)
	skip.size = Vector2(71, 29)
	skip.z_index = 16
	skip.pressed.connect(func() -> void: game.action())
	add_child(skip)
	skip.hide()
	_setup_dialog()
	add_child(selector)
	selector.hide()
	_setup_options()
	_setup_field_hints()
	_setup_fishing()
	lotus_exit = _button("징검다리 그만두기")
	lotus_exit.position = Vector2(8, 8)
	lotus_exit.z_index = 17
	lotus_exit.pressed.connect(func() -> void: game.cancel_lotus())
	add_child(lotus_exit)
	lotus_exit.hide()
	_setup_bullfrog()
	_setup_swing()
	_setup_baseball()
	ready_for_input = true

func _setup_baseball() -> void:
	baseball_exit = _button("야구 그만두기")
	baseball_exit.position = Vector2(8, 8)
	baseball_exit.z_index = 18
	baseball_exit.pressed.connect(func() -> void: game.finish_baseball())
	add_child(baseball_exit)
	baseball_caption = Label.new()
	baseball_caption.position = Vector2(0, 213)
	baseball_caption.size = Vector2(320, 20)
	baseball_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	baseball_caption.add_theme_color_override("font_outline_color", Color("#253148"))
	baseball_caption.add_theme_constant_override("outline_size", 4)
	baseball_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	baseball_caption.z_index = 17
	add_child(baseball_caption)
	baseball_board.position = Vector2(158, 10)
	baseball_board.size = Vector2(154, 20)
	baseball_board.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	baseball_board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	baseball_board.z_index = 17
	baseball_board.add_theme_color_override("font_outline_color", Color("#253148"))
	baseball_board.add_theme_constant_override("outline_size", 4)
	add_child(baseball_board)
	baseball_world_board.game = game
	baseball_world_board.ui_font = ui_font
	baseball_world_board.z_index = 8
	add_child(baseball_world_board)
	baseball_world_board.hide()
	baseball_hud.z_index = 17
	add_child(baseball_hud)
	baseball_hud.setup(game, ui_font)
	baseball_menu.z_index = 17
	baseball_menu.position = Vector2(64, 36)
	baseball_menu.custom_minimum_size = Vector2(192, 0)
	_panel(baseball_menu, Color("#161d35ef"))
	add_child(baseball_menu)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 2)
	baseball_menu.add_child(stack)
	baseball_menu_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	baseball_menu_title.add_theme_font_size_override("font_size", 14)
	stack.add_child(baseball_menu_title)
	for i in 10:
		var choice := _button("")
		choice.add_theme_font_size_override("font_size", 12)
		choice.custom_minimum_size.y = 17
		for style in ["normal", "hover", "pressed"]:
			var box: StyleBox = choice.get_theme_stylebox(style).duplicate()
			box.content_margin_top = 1
			box.content_margin_bottom = 1
			choice.add_theme_stylebox_override(style, box)
		choice.pressed.connect(func() -> void:
			if is_instance_valid(game.baseball):
				game.baseball.choose(i))
		baseball_choices.append(choice)
		stack.add_child(choice)
	set_baseball(false, "")

func set_baseball(on_screen: bool, caption: String, board := "") -> void:
	baseball_board.visible = on_screen and not board.is_empty()
	if baseball_board.text != board:
		baseball_board.text = board
	if not on_screen:
		baseball_menu.hide()
	baseball_exit.visible = on_screen
	baseball_hud.update_for(game.baseball, on_screen and not game.vm.active())
	baseball_caption.visible = on_screen and not baseball_hud.hides_footer()
	if baseball_caption.text != caption:
		baseball_caption.text = caption

func set_baseball_menu(title: String, labels: Array, selected: int) -> void:
	baseball_menu.visible = not labels.is_empty()
	baseball_menu_title.text = title
	for i in baseball_choices.size():
		var choice := baseball_choices[i]
		choice.visible = i < labels.size()
		if choice.visible:
			choice.text = ("▶  " if i == selected else "") + str(labels[i])
	baseball_menu.reset_size()

func _setup_swing() -> void:
	# This guide is in screen space: above the entire map, below text and menus.
	swing_guide.z_index = 8
	add_child(swing_guide)
	swing_exit = _button("그네 그만두기")
	swing_exit.position = Vector2(8, 8)
	swing_exit.z_index = 17
	swing_exit.pressed.connect(func() -> void: game.cancel_swing())
	add_child(swing_exit)
	swing_caption = Label.new()
	swing_caption.position = Vector2(0, 213)
	swing_caption.size = Vector2(320, 20)
	swing_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	swing_caption.add_theme_color_override("font_outline_color", Color("#253148"))
	swing_caption.add_theme_constant_override("outline_size", 4)
	swing_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	swing_caption.z_index = 17
	add_child(swing_caption)
	set_swing(false, "")

func set_swing(on_screen: bool, caption: String) -> void:
	swing_guide.update_for(game.swing if on_screen else null)
	if is_instance_valid(swing_guide.ride) and swing_guide.ride.state == swing_guide.Ride.State.RIDE:
		caption = ""
	swing_exit.visible = on_screen
	swing_caption.visible = on_screen
	if swing_caption.text != caption:
		swing_caption.text = caption

func _setup_bullfrog() -> void:
	bullfrog_exit = _button("대결 그만두기")
	bullfrog_exit.position = Vector2(8, 8)
	bullfrog_exit.z_index = 17
	bullfrog_exit.pressed.connect(func() -> void: game.finish_bullfrog())
	add_child(bullfrog_exit)
	bullfrog_caption = Label.new()
	bullfrog_caption.position = Vector2(0, 213)
	bullfrog_caption.size = Vector2(320, 20)
	bullfrog_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	bullfrog_caption.add_theme_color_override("font_outline_color", Color("#253148"))
	bullfrog_caption.add_theme_constant_override("outline_size", 4)
	bullfrog_caption.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bullfrog_caption.z_index = 17
	add_child(bullfrog_caption)
	set_bullfrog(false, "")

func set_bullfrog(on_screen: bool, caption: String) -> void:
	bullfrog_exit.visible = on_screen
	bullfrog_caption.visible = on_screen
	if bullfrog_caption.text != caption:
		bullfrog_caption.text = caption

func _setup_fishing() -> void:
	fishing_exit = _button("낚시 그만두기")
	fishing_exit.name = "FishingExit"
	fishing_exit.position = Vector2(8.0, 8.0)
	fishing_exit.z_index = 17
	fishing_exit.pressed.connect(func() -> void: game.finish_fishing(false))
	add_child(fishing_exit)
	fishing_art.z_index = 8
	add_child(fishing_art)
	fishing_art.setup(game)
	fishing_hud.z_index = 18
	add_child(fishing_hud)
	fishing_hud.setup(game)
	fishing_tip = Label.new()
	fishing_tip.position = Vector2(8, 224)
	fishing_tip.add_theme_color_override("font_color", Color8(248, 252, 255))
	fishing_tip.add_theme_font_size_override("font_size", 11)
	fishing_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fishing_tip.z_index = 17
	add_child(fishing_tip)
	fishing_success.text = "낚시 성공!"
	fishing_success.position = Vector2(0, 9)
	fishing_success.size.x = 320.0
	fishing_success.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	fishing_success.add_theme_color_override("font_color", Color8(140, 255, 170))
	fishing_success.add_theme_font_size_override("font_size", 16)
	fishing_success.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fishing_success.z_index = 17
	add_child(fishing_success)
	hide_fishing()

func show_fishing(current) -> void:
	fishing_exit.show()
	fishing_tip.show()
	update_fishing(current)

func update_fishing(current) -> void:
	fishing_exit.visible = not current.arcade or current.phase not in [current.Phase.LOBBY, current.Phase.LOG, current.Phase.RANKS, current.Phase.SUMMARY]
	fishing_tip.visible = not current.arcade
	fishing_hud.update_for(current)
	fishing_art.update_for(current)
	if current.arcade:
		fishing_success.hide()
		return
	var message: String = "던질 힘…" if current.charging else current.INSTRUCTIONS[current.phase]
	if fishing_tip.text != message:
		fishing_tip.text = message
	fishing_success.visible = current.phase == current.Phase.WON

func hide_fishing() -> void:
	fishing_exit.hide()
	fishing_tip.hide()
	fishing_success.hide()
	fishing_art.update_for(null)
	fishing_hud.update_for(null)

func _button(text: String) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	return b

func _panel(panel: PanelContainer, tint: Color) -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = tint
	box.set_corner_radius_all(7)
	box.set_content_margin_all(8)
	panel.add_theme_stylebox_override("panel", box)

func _setup_dialog() -> void:
	dialog.z_index = 15
	dialog.position = Vector2(10, 148)
	dialog.custom_minimum_size = Vector2(300, 82)
	_panel(dialog, Color("#161d35ef"))
	var stack := VBoxContainer.new()
	dialog.add_child(stack)
	copy.custom_minimum_size = Vector2(284, 30)
	copy.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stack.add_child(copy)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_END
	stack.add_child(row)
	row.add_child(yes)
	row.add_child(no)
	yes.focus_mode = Control.FOCUS_NONE
	no.focus_mode = Control.FOCUS_NONE
	yes.pressed.connect(func() -> void:
		if not game.paused: game.vm.confirm(true))
	no.pressed.connect(func() -> void:
		if not game.paused: game.vm.confirm(false))
	add_child(dialog)
	dialog.hide()

func _setup_options() -> void:
	options.z_index = 20
	options.position = Vector2(63, 12)
	options.custom_minimum_size = Vector2(194, 0)
	_panel(options, Color("#182a41fa"))
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 2)
	options.add_child(stack)
	var title_label := Label.new()
	title_label.text = "설정"
	title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	stack.add_child(title_label)
	var audio_row := HBoxContainer.new()
	stack.add_child(audio_row)
	options_music = _button("음악 끄기")
	options_music.pressed.connect(func() -> void:
		game.set_music_enabled(not bool(game.save_data.get("music_enabled", true)))
		_refresh_options()
	)
	options_music.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	audio_row.add_child(options_music)
	options_sfx = _button("효과음 끄기")
	options_sfx.pressed.connect(func() -> void:
		var enabled: bool = not bool(game.save_data.get("sfx_enabled", true))
		game.set_sfx_enabled(enabled)
		if enabled:
			game.play_sfx("ui_select")
		_refresh_options()
	)
	options_sfx.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	audio_row.add_child(options_sfx)
	options_display = _button(DISPLAY_MODE_LABELS[0])
	options_display.pressed.connect(func() -> void:
		var next := (DISPLAY_MODES.find(_options_display_mode()) + 1) % DISPLAY_MODES.size()
		game.set_display_present_mode(DISPLAY_MODES[next])
		_refresh_options()
	)
	stack.add_child(options_display)
	smooth_btn.text = "부드럽게 표현"
	smooth_btn.focus_mode = Control.FOCUS_NONE
	smooth_btn.toggled.connect(func(on: bool) -> void:
		game.set_display_present_mode("smooth" if on else "fit")
		_refresh_options()
	)
	stack.add_child(smooth_btn)
	record_button = _button("성능 기록 시작")
	record_button.pressed.connect(func() -> void: game.toggle_recording())
	stack.add_child(record_button)
	copy_log_button = _button("최근 성능 기록 복사")
	copy_log_button.pressed.connect(func() -> void: game.copy_performance_log())
	copy_log_button.disabled = true
	stack.add_child(copy_log_button)
	options_restart = _button("처음부터 다시 시작")
	options_restart.pressed.connect(_ask_restart)
	stack.add_child(options_restart)
	var back := _button("게임으로 돌아가기")
	back.pressed.connect(toggle_options)
	stack.add_child(back)
	var quit_button := _button("저장하고 끝내기")
	quit_button.pressed.connect(func() -> void:
		if game.preview_mode or game.startup_phase < 2 or game.vm.active() or game.write_save():
			get_tree().quit()
		else:
			notify("지금은 저장할 수 없어요.")
	)
	stack.add_child(quit_button)
	add_child(options)
	options.hide()
	restart_panel.z_index = 21
	restart_panel.position = Vector2(30, 79)
	restart_panel.custom_minimum_size = Vector2(260, 0)
	_panel(restart_panel, Color("#182a41fa"))
	var confirm := VBoxContainer.new()
	restart_panel.add_child(confirm)
	var warning := Label.new()
	warning.text = "처음부터 다시 시작할까요?\n현재 이야기 진행은 초기화돼요."
	warning.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	confirm.add_child(warning)
	var choices := HBoxContainer.new()
	choices.alignment = BoxContainer.ALIGNMENT_CENTER
	confirm.add_child(choices)
	restart_no = _button("취소")
	restart_no.pressed.connect(_cancel_restart)
	choices.add_child(restart_no)
	restart_yes = _button("처음부터 시작")
	restart_yes.pressed.connect(_confirm_restart)
	choices.add_child(restart_yes)
	add_child(restart_panel)
	restart_panel.hide()

func _options_display_mode() -> String:
	var saved := str(game.save_data.get("display_present_mode", "smooth" if game.save_data.get("smooth", false) else "fit"))
	return saved if saved in DISPLAY_MODES else "fit"

func _refresh_options() -> void:
	options_sfx.text = "효과음 끄기" if bool(game.save_data.get("sfx_enabled", true)) else "효과음 켜기"
	options_music.text = "음악 끄기" if bool(game.save_data.get("music_enabled", true)) else "음악 켜기"
	var mode := _options_display_mode()
	options_display.text = DISPLAY_MODE_LABELS[DISPLAY_MODES.find(mode)]
	smooth_btn.set_pressed_no_signal(mode == "smooth")
	options_restart.disabled = game.preview_mode

func _ask_restart() -> void:
	if not options.visible or options_restart.disabled:
		return
	game.play_sfx("ui_select")
	options.hide()
	restart_panel.show()
	game.paused = true

func _cancel_restart() -> void:
	game.play_sfx("ui_close")
	restart_panel.hide()
	options.show()
	game.paused = true

func _confirm_restart() -> void:
	if not restart_panel.visible or game.preview_mode:
		return
	restart_panel.hide()
	game.paused = false
	if not game.restart_story():
		options.show()
		game.paused = true
		notify("다시 시작할 수 없어요. 기존 진행은 유지됐어요.")

func _setup_field_hints() -> void:
	field_hint_layer.z_index = 9
	add_child(field_hint_layer)
	for _i in 6:
		var sprite := Sprite2D.new()
		sprite.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		field_hint_layer.add_child(sprite)
		sprite.hide()
		field_hint_sprites.append(sprite)

func set_field_hints(hints: Array[Dictionary]) -> void:
	field_hints = hints
	var tick := int(Time.get_ticks_msec() / 110.0)
	for i in field_hint_sprites.size():
		var sprite := field_hint_sprites[i]
		if i >= hints.size():
			sprite.hide()
			continue
		var row := hints[i]
		var name := str(row["set"]).strip_edges()
		if name.is_empty():
			name = "pushbutton01"
		if not field_hint_frames.has(name):
			var frames: Array = game.data.frames_in("images/ui/" + name)
			if frames.is_empty():
				frames = game.data.frames_in("images/ui/pushbutton01")
			field_hint_frames[name] = frames
		var list: Array = field_hint_frames[name]
		if list.is_empty():
			sprite.hide()
		else:
			sprite.texture = list[posmod(tick, list.size())]
			sprite.position = (row["at"] as Vector2).round()
			sprite.show()

func map_changed() -> void:
	if ready_for_input:
		hide_picture()
		clear_say_bubbles()
		for id in overlays.keys():
			if not bool(overlays[id]["persist"]):
				_remove_overlay(str(id), 0.0)

func toggle_options() -> void:
	if game.demo_exiting or game.selection_pending:
		return
	if restart_panel.visible:
		_cancel_restart()
		return
	if not options.visible and (game.startup_phase == 15 or (game.startup_phase == 2 and game.vm.active())):
		return
	options.visible = not options.visible
	game.play_sfx("ui_select" if options.visible else "ui_close")
	game.paused = options.visible
	_refresh_options()
	if not options.visible and game.startup_phase == 2:
		game.write_save()

func set_fade(alpha: float, secs: float) -> void:
	if fade_tween != null:
		fade_tween.kill()
	if secs <= 0.0:
		fade.color.a = alpha
	else:
		fade_tween = create_tween()
		fade_tween.tween_property(fade, "color:a", alpha, secs)

func show_prompt(text: String, yes_text: String, no_text: String, actor: String) -> void:
	copy.text = text
	if not actor.is_empty() and not text.is_empty():
		var matches: Array = game.actor_list(actor)
		# An authored voice can call from another room without spawning a sprite.
		var id: String = matches[0].actor_id if not matches.is_empty() else game._resolve(actor)
		var props: Dictionary = game.data.characters.get(id, {})
		var display_name := str(props.get("name", ""))
		if not display_name.is_empty():
			copy.text = "%s\n%s" % [display_name, text]
	copy.visible = not text.is_empty()
	yes.text = yes_text
	no.text = no_text
	no.visible = not no_text.is_empty()
	dialog.show()

func clear_prompt() -> void:
	dialog.hide()
	clear_say_bubbles()

func hide_picture() -> void:
	picture_phase = ""
	picture_back.hide()
	picture_previous.hide()
	picture_previous.texture = null
	scene_picture.hide()
	scene_picture.texture = null

func picture(tex: Texture2D, step: Dictionary) -> bool:
	if tex == null:
		return false
	var previous := scene_picture.texture if picture_phase in ["showing", "crossing", "holding", "held"] else null
	picture_previous.texture = previous
	picture_previous.visible = previous != null
	picture_previous.modulate.a = 1.0
	picture_back.visible = str(step.get("bg", "black")).strip_edges().to_lower() != "keep"
	picture_back.modulate.a = 1.0
	picture_phase = "crossing" if previous != null else "showing"
	picture_seconds = maxf(0.12, float(step.get("transition_sec", 0.5))) * 2.0
	picture_hold = maxf(0.0, float(step.get("val", 3.0)))
	picture_auto = game.on(step.get("auto", true))
	picture_locked = game.on(step.get("force", step.get("locked", false)))
	picture_tapped = false
	picture_wipe = str(step.get("transition", "fade")).strip_edges().to_lower() == "wipe"
	picture_elapsed = 0.0
	scene_picture.texture = tex
	scene_picture.show()
	_picture_blend(0.0)
	return true

func begin_picture_removal(step: Dictionary) -> bool:
	if picture_phase.is_empty():
		return false
	picture_previous.hide()
	picture_previous.texture = null
	picture_phase = "removing"
	picture_wipe = str(step.get("transition", "fade")).strip_edges().to_lower() == "wipe"
	picture_seconds = maxf(0.12, float(step.get("val", picture_seconds))) * 2.0
	picture_elapsed = 0.0
	_picture_blend(1.0)
	return true

func tap_picture() -> void:
	if picture_phase == "holding" and not picture_locked:
		picture_tapped = true

func _picture_blend(amount: float) -> void:
	if picture_phase == "removing":
		picture_back.modulate.a = amount
	scene_picture.modulate.a = 1.0 if picture_wipe else amount
	picture_previous.modulate.a = 1.0 if picture_wipe else 1.0 - amount
	var edge := size.x
	if picture_wipe and amount < 1.0 and scene_picture.texture != null:
		var source := scene_picture.texture.get_size()
		var fitted := source.x * minf(size.x / source.x, size.y / source.y)
		edge = floorf((size.x - fitted) * 0.5 + fitted * amount)
	picture_clip.size.x = edge

func update_picture(dt: float) -> bool:
	# Signal completion exactly once. A completed slide stays up behind SAY
	# until the next picture, explicit removal, or normal event cleanup.
	if picture_phase in ["", "held"]:
		return false
	picture_elapsed += dt
	if picture_phase == "holding":
		if picture_elapsed + 0.00001 >= PICTURE_MIN_HOLD and (picture_tapped or (picture_auto and picture_elapsed + 0.00001 >= picture_hold)):
			picture_phase = "held"
			return true
		return false
	var complete := picture_elapsed + 0.00001 >= picture_seconds
	var p := 1.0 if complete else picture_elapsed / picture_seconds
	_picture_blend(1.0 - p if picture_phase == "removing" else p)
	if not complete:
		return false
	if picture_phase == "removing":
		hide_picture()
		return true
	picture_previous.hide()
	picture_previous.texture = null
	picture_elapsed = 0.0
	picture_phase = "holding"
	return false

func clear_say_bubbles() -> void:
	for row: Dictionary in bubble_rows:
		row["sprite"].hide()
		row["sprite"].queue_free()
	bubble_rows.clear()

func show_say_bubbles(step: Dictionary) -> void:
	clear_say_bubbles()
	var token := str(step.get("bubble", "default")).strip_edges().to_lower()
	if token in ["0", "0.0", "false", "f", "no", "n", "off", "none", "null", "hide", "clear"]:
		return
	var target := str(step.get("bubble_target", "")).strip_edges()
	if target.is_empty():
		target = str(step.get("who", step.get("target", ""))).strip_edges()
	if target.is_empty():
		return
	var set_name: String = token.replace("\\", "/").get_file() if token.begins_with("speechbubble") else "speechbubble%02d" % clampi(int(BUBBLE_TOKENS.get(token, token.to_int() if token.is_valid_int() else 1)), 1, 9)
	if not bubble_frames.has(set_name):
		var found: Array[Texture2D] = game.data.frames_in("images/ui/" + set_name)
		if found.is_empty():
			found = game.data.frames_in("images/ui", set_name + "_")
		if found.is_empty():
			found = game.data.frames_in("images/ui/speechbubble01")
		bubble_frames[set_name] = found
	var frames: Array[Texture2D] = bubble_frames[set_name]
	if frames.is_empty():
		return
	bubble_elapsed = 0.0
	for actor in game.actor_list(target):
		var sprite := Sprite2D.new()
		sprite.z_index = 13
		sprite.texture = frames[0]
		add_child(sprite)
		bubble_rows.append({"sprite": sprite, "actor": actor, "frames": frames})
	_update_say_bubbles(0.0)

func _update_say_bubbles(dt: float) -> void:
	if bubble_rows.is_empty():
		return
	bubble_elapsed += dt
	for row: Dictionary in bubble_rows:
		var actor: Variant = row["actor"]
		var sprite: Sprite2D = row["sprite"]
		if not is_instance_valid(actor) or not actor.visible or actor.visual.texture == null:
			sprite.hide()
			continue
		var frames: Array[Texture2D] = row["frames"]
		sprite.texture = frames[floori(bubble_elapsed / 0.14) % frames.size()]
		var feet: Vector2 = game._world_to_hud(actor.position)
		var extent: Vector2 = actor.visual.texture.get_size()
		var draw_scale: float = actor.art_zoom() * game.zoom * 0.5
		var anchor := feet + Vector2(10.0, -10.0 - extent.y * draw_scale -
			(actor.height_offset + actor.ground_jump) * game.zoom * 0.5)
		sprite.position = anchor.round()
		sprite.show()

func _remove_overlay(id: String, seconds: float) -> void:
	if not overlays.has(id):
		return
	var row: Dictionary = overlays[id]
	var node: Node2D = row["node"]
	var prior: Tween = row["tween"]
	if prior != null and prior.is_valid():
		prior.kill()
	if seconds <= 0.0:
		overlays.erase(id)
		node.hide()
		node.queue_free()
		return
	var out := create_tween()
	row["tween"] = out
	var offset: Vector2 = row["offset"]
	if offset != Vector2.ZERO:
		node.modulate.a = 1.0
		node.position = row["rest"]
	_tween_overlay_exit(out, id, node, row["rest"], offset, seconds)

func _tween_overlay_exit(tween: Tween, id: String, node: Node2D, rest: Vector2, offset: Vector2, seconds: float) -> void:
	if offset == Vector2.ZERO:
		tween.tween_property(node, "modulate:a", 0.0, seconds)
	else:
		tween.tween_property(node, "position", rest - offset, seconds)
	tween.tween_callback(func() -> void:
		if overlays.has(id) and overlays[id]["node"] == node:
			overlays.erase(id)
		node.hide()
		node.queue_free()
	)

func overlay_active(id: String) -> bool:
	return overlays.has(id)

func overlay(step: Dictionary) -> void:
	var id := str(step.get("overlay_id", step.get("id", ""))).strip_edges()
	if str(step.get("action", "show")).to_lower() == "remove":
		if id.is_empty():
			clear_overlays()
		else:
			_remove_overlay(id, float(step.get("disappear", step.get("disappear_sec", 0.0))))
		return
	var text: String = game.line_text(str(step.get("text", step.get("label", ""))))
	if text.strip_edges().is_empty():
		return
	if id.is_empty():
		id = "ov_" + str(Time.get_ticks_usec())
	_remove_overlay(id, 0.0)
	var node := OverlayText.new()
	node.setup(text, step, game.data, overlay_fonts, size)
	var rest := node.position
	var scroll := str(step.get("mode", "fade")).to_lower() == "scroll"
	var offset := node.scroll_offset(str(step.get("scroll_enter", step.get("from", "left"))), size) if scroll else Vector2.ZERO
	var appear := maxf(0.0, float(step.get("appear", step.get("appear_sec", 0.5))))
	var delay := maxf(0.0, float(step.get("delay", 0.0)))
	node.position = rest + offset
	node.modulate.a = 1.0 if scroll or (appear == 0.0 and delay == 0.0) else 0.0
	add_child(node)
	var anim := create_tween()
	overlays[id] = {"node": node, "tween": anim, "persist": step.get("persist", false),
		"offset": offset, "rest": rest}
	if delay > 0.0:
		anim.tween_interval(delay)
	if scroll:
		anim.tween_property(node, "position", rest, appear)
	else:
		anim.tween_property(node, "modulate:a", 1.0, appear)
	if not (bool(step.get("hold_forever", false)) or bool(step.get("infinite_hold", false))):
		anim.tween_interval(maxf(0.0, float(step.get("hold", step.get("hold_sec", 2.0)))))
		var disappear := maxf(0.0, float(step.get("disappear", step.get("disappear_sec", 0.5))))
		_tween_overlay_exit(anim, id, node, rest, offset, disappear)

func clear_overlays() -> void:
	for id in overlays.keys():
		_remove_overlay(str(id), 0.0)

func choose_character(kids: Array) -> void:
	selector.z_index = 20
	selector.position = Vector2(25, 44)
	selector.custom_minimum_size = Vector2(270, 155)
	_panel(selector, Color("#192740fa"))
	var stack := VBoxContainer.new()
	selector.add_child(stack)
	var title := Label.new()
	title.text = "어떤 친구와 시작할까?"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	stack.add_child(title)
	var grid := GridContainer.new()
	grid.columns = 3
	stack.add_child(grid)
	for kid in kids:
		var spec: Dictionary = game.data.characters.get(kid, {})
		var pick := _button(str(spec.get("name", kid)))
		pick.custom_minimum_size = Vector2(80, 48)
		pick.pressed.connect(_select.bind(str(kid)))
		grid.add_child(pick)
	selector.show()
	set_fade(0.5, 0.2)

func _select(id: String) -> void:
	game.play_sfx("ui_select")
	game.select_starting_character(id)

func cover_character_choice(covered: Callable) -> void:
	# The dimmer behind the picker stays unchanged; a separate transparent
	# cover darkens the whole composition without a jump in brightness.
	get_viewport().gui_release_focus()
	selector_cover.color.a = 0.0
	selector_cover.show()
	var transition := create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	transition.tween_property(selector_cover, "color:a", 1.0, 0.55)
	transition.tween_callback(covered)

func finish_character_choice() -> void:
	selector.hide()
	selector_cover.hide()

func notify(text: String) -> void:
	tip.text = text
	toast_timer.start(3.5)

func render_state(dt: float = 0.0) -> void:
	_update_say_bubbles(dt)
	baseball_world_board.update_for(game.baseball)
	update_startup_buttons()

func update_startup_buttons() -> void:
	if game.startup_phase < 2:
		options_button.visible = true
		options_button.modulate.a = 1.0 - fade.color.a
	elif game.startup_phase == 15:
		options_button.visible = false
		options_button.modulate.a = 1.0
	skip.visible = game.vm.can_skip() and not game.demo_exiting and not dialog.visible and not options.visible

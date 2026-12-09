extends Control
## All overlay and input controls live outside the low-resolution world texture.
var game
var ui_font: Font
var overlays: Dictionary = {}
var options_button: Button
var fade := ColorRect.new()
var fade_tween: Tween
var dialog := PanelContainer.new()
var copy := Label.new()
var yes := Button.new()
var no := Button.new()
var options := PanelContainer.new()
var smooth_btn := CheckButton.new()
var options_music: Button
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
var scene_picture := TextureRect.new()
var picture_tween: Tween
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
var baseball_scores := Label.new()
var baseball_board := Label.new()
var baseball_world_board := preload("res://runtime/baseball_scoreboard.gd").new()
var baseball_bar: ColorRect
var baseball_menu := PanelContainer.new()
var baseball_menu_title := Label.new()
var baseball_choices: Array[Button] = []
var baseball_parts: Array[ColorRect] = []
var swing_exit: Button
var swing_caption: Label
var lotus_exit: Button
var bullfrog_exit: Button
var bullfrog_caption: Label
var fishing_exit: Button
var fishing_tip: Label
var fishing_gauge: ProgressBar


func setup(target: Node, font: Font) -> void:
	game = target
	ui_font = font
	size = Vector2(320, 240)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var own_theme := Theme.new()
	own_theme.default_font = font
	own_theme.default_font_size = 12
	theme = own_theme
	scene_picture.position = Vector2.ZERO
	scene_picture.size = size
	scene_picture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	scene_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	scene_picture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scene_picture.z_index = 10
	add_child(scene_picture)
	scene_picture.hide()
	fade.size = size
	fade.color = Color.TRANSPARENT
	fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fade.z_index = 12
	add_child(fade)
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
	baseball_bar = ColorRect.new()
	baseball_bar.position = Vector2(55, 192)
	baseball_bar.size = Vector2(210, 12)
	baseball_bar.color = Color("#273145")
	baseball_bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	baseball_bar.z_index = 17
	add_child(baseball_bar)
	for tint: Color in [Color("#ed665f"), Color("#ed665f"), Color("#53bb61"), Color("#f4c64c"), Color.WHITE]:
		var band := ColorRect.new()
		band.color = tint
		band.mouse_filter = Control.MOUSE_FILTER_IGNORE
		baseball_bar.add_child(band)
		baseball_parts.append(band)
	baseball_scores.position = Vector2(8, 57)
	baseball_scores.size = Vector2(304, 142)
	baseball_scores.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	baseball_scores.add_theme_color_override("font_outline_color", Color("#253148"))
	baseball_scores.add_theme_constant_override("outline_size", 5)
	baseball_scores.mouse_filter = Control.MOUSE_FILTER_IGNORE
	baseball_scores.z_index = 17
	add_child(baseball_scores)
	baseball_scores.hide()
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
	set_baseball(false, "", false, 0.5, 0.0, 0.0, 0.0)

func set_baseball(on_screen: bool, caption: String, gauge: bool, marker: float, sweet: float, power: float, trap: float, board := "") -> void:
	baseball_board.visible = on_screen and not board.is_empty()
	if baseball_board.text != board:
		baseball_board.text = board
	if not on_screen:
		baseball_scores.hide()
		baseball_menu.hide()
	baseball_exit.visible = on_screen
	baseball_caption.visible = on_screen
	if baseball_caption.text != caption:
		baseball_caption.text = caption
	baseball_bar.visible = on_screen and gauge
	if baseball_bar.visible:
		var starts := [0.5 - sweet - trap, 0.5 + sweet, 0.5 - sweet, 0.5 - power, marker]
		var widths := [trap, trap, sweet * 2, power * 2, 0.015]
		for i in baseball_parts.size():
			baseball_parts[i].position = Vector2(210 * starts[i], -2 if i == 4 else 0)
			baseball_parts[i].size = Vector2(210 * widths[i], 16 if i == 4 else 12)

func set_baseball_menu(title: String, labels: Array, selected: int) -> void:
	baseball_scores.hide()
	baseball_menu.visible = not labels.is_empty()
	baseball_menu_title.text = title
	for i in baseball_choices.size():
		var choice := baseball_choices[i]
		choice.visible = i < labels.size()
		if choice.visible:
			choice.text = ("▶  " if i == selected else "") + str(labels[i])
	baseball_menu.reset_size()

func show_baseball_lines(lines: Array) -> void:
	baseball_menu.hide()
	baseball_scores.text = "\n".join(lines)
	baseball_scores.show()

func show_baseball_scores(table: Array, footer := "") -> void:
	var lines: Array[String] = ["야구 기록"]
	if table.is_empty():
		lines.append("아직 기록이 없어요")
	for i in mini(5, table.size()):
		var entry: Dictionary = table[i]
		var id := str(entry.get("char", ""))
		var spec: Dictionary = game.data.characters.get(id, {})
		var name := str(spec.get("display_name", spec.get("name_ko", spec.get("name", id))))
		lines.append("%d. %s  %dm" % [i + 1, name, int(entry.get("score", 0))])
	if not footer.is_empty():
		lines.append(footer)
	show_baseball_lines(lines)

func _setup_swing() -> void:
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
	fishing_tip = Label.new()
	fishing_tip.position = Vector2(8, 215)
	fishing_tip.add_theme_color_override("font_outline_color", Color("#253148"))
	fishing_tip.add_theme_constant_override("outline_size", 4)
	fishing_tip.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fishing_tip.z_index = 17
	add_child(fishing_tip)
	fishing_gauge = ProgressBar.new()
	fishing_gauge.position = Vector2(295, 76)
	fishing_gauge.size = Vector2(12, 88)
	fishing_gauge.fill_mode = ProgressBar.FILL_BOTTOM_TO_TOP
	fishing_gauge.max_value = 1.0
	fishing_gauge.step = 0.0
	fishing_gauge.show_percentage = false
	fishing_gauge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fishing_gauge.z_index = 17
	add_child(fishing_gauge)
	hide_fishing()

func show_fishing(message: String) -> void:
	fishing_exit.show()
	fishing_tip.show()
	update_fishing(message, 0.0, false)

func update_fishing(message: String, power: float, show_power: bool) -> void:
	if fishing_tip.text != message:
		fishing_tip.text = message
	fishing_gauge.visible = show_power
	if show_power:
		fishing_gauge.value = power

func hide_fishing() -> void:
	fishing_exit.hide()
	fishing_tip.hide()
	fishing_gauge.hide()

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
	options_music = _button("음악 끄기")
	options_music.pressed.connect(func() -> void:
		game.set_music_enabled(not bool(game.save_data.get("music_enabled", true)))
		_refresh_options()
	)
	stack.add_child(options_music)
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
	options_music.text = "음악 끄기" if bool(game.save_data.get("music_enabled", true)) else "음악 켜기"
	var mode := _options_display_mode()
	options_display.text = DISPLAY_MODE_LABELS[DISPLAY_MODES.find(mode)]
	smooth_btn.set_pressed_no_signal(mode == "smooth")
	options_restart.disabled = game.preview_mode

func _ask_restart() -> void:
	if not options.visible or options_restart.disabled:
		return
	options.hide()
	restart_panel.show()
	game.paused = true

func _cancel_restart() -> void:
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
	if restart_panel.visible:
		_cancel_restart()
		return
	if not options.visible and (game.startup_phase == 15 or (game.startup_phase == 2 and game.vm.active())):
		return
	options.visible = not options.visible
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
		if not matches.is_empty():
			var props: Dictionary = game.data.characters.get(matches[0].actor_id, {})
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
	if picture_tween != null:
		picture_tween.kill()
	scene_picture.hide()
	scene_picture.texture = null

func picture(tex: Texture2D, transition: String = "") -> bool:
	if tex == null:
		return false
	if picture_tween != null:
		picture_tween.kill()
	scene_picture.texture = tex
	scene_picture.modulate.a = 1.0
	scene_picture.show()
	if transition.to_lower() == "fade":
		scene_picture.modulate.a = 0.0
		picture_tween = create_tween()
		picture_tween.tween_property(scene_picture, "modulate:a", 1.0, 0.5)
	return true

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
		var draw_scale: float = actor.base_zoom * actor.event_zoom * game.zoom * 0.5
		var anchor := feet + Vector2(10.0, -10.0 - extent.y * draw_scale -
			(actor.height_offset + actor.ground_jump) * game.zoom * 0.5)
		sprite.position = anchor.round()
		sprite.show()

func _remove_overlay(id: String, fade_sec: float) -> void:
	if not overlays.has(id):
		return
	var data: Dictionary = overlays[id]
	var node: Label = data["node"]
	var tween: Tween = data["tween"]
	overlays.erase(id)
	if tween.is_valid():
		tween.kill()
	if fade_sec > 0.0:
		var out := create_tween()
		out.tween_property(node, "modulate:a", 0.0, fade_sec)
		out.tween_callback(node.queue_free)
	else:
		node.queue_free()

func overlay_active(id: String) -> bool:
	return overlays.has(id)

func overlay(step: Dictionary) -> void:
	var id := str(step.get("overlay_id", "overlay"))
	if str(step.get("action", "show")) == "remove":
		_remove_overlay(id, float(step.get("disappear", 0.0)))
		return
	_remove_overlay(id, 0.0)
	var text: String = game.line_text(str(step.get("text", "")))
	if text.is_empty():
		return
	var label := Label.new()
	label.text = text
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.size = Vector2(300, 65)
	label.z_index = 11
	var font_size := clampi(int(step.get("size", 16)), 8, 50)
	label.add_theme_font_size_override("font_size", font_size)
	var rgb := str(step.get("color", "255,255,255")).split(",")
	if rgb.size() == 3:
		label.add_theme_color_override("font_color", Color8(int(rgb[0]), int(rgb[1]), int(rgb[2])))
	label.add_theme_constant_override("outline_size", 3)
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	var anchor := str(step.get("anchor", "center"))
	var target := Vector2(10.0 + float(step.get("margin_x", 0)), 86.0 + float(step.get("margin_y", 0)))
	match anchor:
		"top", "top_left", "top_right":
			target.y = float(step.get("margin_y", 0)) - 15.0
		"bottom", "bottom_left", "bottom_right":
			target.y = 171.0 - float(step.get("margin_y", 0))
	if anchor.ends_with("right"):
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		target.x = 10.0 - float(step.get("margin_x", 0))
	elif anchor.ends_with("left"):
		label.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	label.position = target
	add_child(label)
	var appear := maxf(0.0, float(step.get("appear", 0.2)))
	var delay := maxf(0.0, float(step.get("delay", 0.0)))
	var anim := create_tween()
	overlays[id] = {"node": label, "tween": anim, "persist": step.get("persist", false)}
	label.modulate.a = 0.0
	if delay > 0.0:
		anim.tween_interval(delay)
	if str(step.get("mode", "")) == "scroll":
		label.position.x += -320.0 if step.get("scroll_enter", "left") == "left" else 320.0
		anim.tween_property(label, "position", target, appear)
		anim.parallel().tween_property(label, "modulate:a", 1.0, appear)
	else:
		anim.tween_property(label, "modulate:a", 1.0, appear)
	if not bool(step.get("hold_forever", false)):
		anim.tween_interval(maxf(0.0, float(step.get("hold", 2.0))))
		anim.tween_property(label, "modulate:a", 0.0, maxf(0.0, float(step.get("disappear", 0.25))))
		anim.tween_callback(func() -> void:
			if overlays.has(id) and overlays[id]["node"] == label:
				overlays.erase(id)
			label.queue_free()
		)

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
	selector.hide()
	game.enter_field(id)

func notify(text: String) -> void:
	tip.text = text
	toast_timer.start(3.5)

func render_state(dt: float = 0.0) -> void:
	_update_say_bubbles(dt)
	baseball_world_board.update_for(game.baseball)
	if game.startup_phase < 2:
		options_button.visible = true
	elif game.startup_phase == 15:
		options_button.visible = false
	skip.visible = game.vm.can_skip() and not dialog.visible and not options.visible

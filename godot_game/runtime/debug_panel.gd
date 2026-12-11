extends Control
## Session-only developer controls; sampling is opt-in and never writes a file.
const SIZE := Vector2(320, 240)
const MODES := ["원래대로", "끔", "켬"]
const ZOOM_MODES := ["원래대로", "1배", "2배"]

var game
var cover := ColorRect.new()
var panel := PanelContainer.new()
var meter := Label.new()
var status := Label.new()
var buttons: Array[Button] = []
var show_zones := false
var shear_mode := 0
var tilt_mode := 0
var zoom_mode := 0
var selection := 0
var _last_us := 0
var _elapsed_us := 0
var _frames := 0
var _worst_us := 0
var _shown_zones := false

func setup(host: Node) -> void:
	game = host
	size = SIZE
	mouse_filter = MOUSE_FILTER_IGNORE
	cover.size = SIZE
	cover.color = Color(0, 0, 0, 0.55)
	cover.mouse_filter = MOUSE_FILTER_STOP
	cover.z_index = 80
	add_child(cover)
	cover.hide()
	panel.position = Vector2(53, 15)
	panel.custom_minimum_size.x = 214
	game.ui._panel(panel, Color("#182a41"))
	cover.add_child(panel)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 2)
	panel.add_child(stack)
	var title := Label.new()
	title.text = "디버그  |  SELECT / F3"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	stack.add_child(title)
	stack.add_child(status)
	for index in 6:
		var button: Button = game.ui._button("")
		button.pressed.connect(_activate.bind(index))
		stack.add_child(button)
		buttons.append(button)
	meter.position = Vector2(100, 4)
	meter.custom_minimum_size.x = 120
	meter.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	meter.add_theme_color_override("font_shadow_color", Color.BLACK)
	meter.add_theme_constant_override("shadow_offset_x", 1)
	meter.add_theme_constant_override("shadow_offset_y", 1)
	meter.add_theme_constant_override("outline_size", 6)
	meter.add_theme_color_override("font_outline_color", Color("#10192a"))
	meter.mouse_filter = MOUSE_FILTER_IGNORE
	meter.z_index = 70
	add_child(meter)
	meter.hide()

func is_open() -> bool:
	return cover.visible

func camera_available() -> bool:
	return game.startup_phase == 2 and not game.vm.active() and not game.field_activity_active()

func toggle() -> void:
	if is_open():
		cover.hide()
		game.paused = false
		_reset_window()
	elif not game.paused and not game.demo_exiting and not game.selection_pending:
		game.paused = true
		selection = 0
		cover.show()
		_refresh()

func consume_navigation(event: InputEvent) -> bool:
	if not is_open():
		return false
	if event.is_action_pressed("menu") or event.is_action_pressed("jump"):
		toggle()
		return true
	if event.is_action_pressed("go_up") or event.is_action_pressed("go_down"):
		var direction := -1 if event.is_action_pressed("go_up") else 1
		for _i in buttons.size():
			selection = posmod(selection + direction, buttons.size())
			if not buttons[selection].disabled:
				break
		_refresh()
		return true
	if event.is_action_pressed("confirm"):
		_activate(selection)
		return true
	return false

func _refresh() -> void:
	status.text = "↑↓ 선택 · A 적용 · B 닫기"
	var can_compare := camera_available()
	if not can_compare:
		status.text = "카메라 비교는 자유 이동 중에 가능"
	buttons[0].text = "실시간 FPS: " + ("켬" if meter.visible else "끔")
	buttons[1].text = "이벤트 구역: " + ("켬" if show_zones else "끔")
	buttons[2].text = "쉬어: " + MODES[shear_mode]
	buttons[3].text = "틸트: " + MODES[tilt_mode]
	buttons[4].text = "줌: " + ZOOM_MODES[zoom_mode]
	buttons[5].text = "게임으로 돌아가기"
	for i in buttons.size():
		buttons[i].disabled = i >= 2 and i <= 4 and not can_compare
		if selection == i:
			buttons[i].text = "▶ " + buttons[i].text

func _activate(index: int) -> void:
	if not is_open() or buttons[index].disabled:
		return
	selection = index
	match index:
		0:
			meter.visible = not meter.visible
			meter.text = "FPS 측정 중…"
			_reset_window()
		1: show_zones = not show_zones
		2: shear_mode = (shear_mode + 1) % MODES.size()
		3: tilt_mode = (tilt_mode + 1) % MODES.size()
		4: zoom_mode = (zoom_mode + 1) % ZOOM_MODES.size()
		5:
			toggle()
			return
	_refresh()

func _reset_window() -> void:
	_last_us = 0
	_elapsed_us = 0
	_frames = 0
	_worst_us = 0

func tick() -> void:
	if meter.visible:
		if not game.paused:
			sample_frame(Time.get_ticks_usec())
		elif _last_us != 0:
			_reset_window()
	var draw_zones: bool = show_zones and game.output.visible and not game.field_activity_active()
	if draw_zones or _shown_zones:
		queue_redraw()
	_shown_zones = draw_zones

func sample_frame(now: int) -> void:
	var frame_us := now - _last_us if _last_us != 0 else 0
	_last_us = now
	if frame_us <= 0:
		return
	_elapsed_us += frame_us
	_frames += 1
	_worst_us = maxi(_worst_us, frame_us)
	if _elapsed_us < 1000000:
		return
	meter.text = "%.0f FPS  ·  최장 %.1f ms" % [
		float(_frames) * 1000000.0 / float(_elapsed_us), float(_worst_us) / 1000.0]
	var ink := Color("#ffc18b") if _worst_us > 34000 else Color.WHITE
	meter.add_theme_color_override("font_color", ink)
	_reset_window()
	_last_us = now

func _draw() -> void:
	if not _shown_zones:
		return
	for zone: Variant in game.world_map.get("event_zones", []):
		if not zone is Dictionary:
			continue
		var box: Rect2 = game._zone_rect(zone)
		if not box.has_area():
			continue
		var shape := PackedVector2Array()
		for p: Vector2 in [box.position, Vector2(box.end.x, box.position.y), box.end, Vector2(box.position.x, box.end.y), box.position]:
			shape.append(game._world_to_hud(p))
		if not Rect2(Vector2.ZERO, SIZE).intersects(Rect2(shape[0], Vector2.ZERO).expand(shape[1]).expand(shape[2]).expand(shape[3])):
			continue
		var tint := Color("#ffe16a") if game._zone_ok(zone) else Color("#ec88fc")
		draw_polyline(shape, tint, 1.0)

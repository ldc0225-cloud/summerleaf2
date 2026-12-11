extends Control
## 320×240 logical overlay; all actions still use one pointer.
const Fishing := preload("res://runtime/fishing.gd")
const Phase := Fishing.Phase
const FOAM := Color8(226, 247, 242)
const MINT := Color8(144, 243, 204)
const GOLD := Color8(255, 222, 132)
const MUTED := Color8(185, 214, 220)
var game
var content := Control.new()
var ribbon := Label.new()
var signature := ""
var action_buttons: Dictionary = {}

func setup(host) -> void:
	game = host
	size = Vector2(320, 240)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	content.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(content)
	add_child(ribbon)
	ribbon.position = Vector2(8, 216)
	ribbon.size = Vector2(304, 21)
	ribbon.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	ribbon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ribbon.add_theme_color_override("font_color", FOAM)
	ribbon.add_theme_color_override("font_outline_color", Color8(16, 38, 50))
	ribbon.add_theme_constant_override("outline_size", 6)
	ribbon.add_theme_font_size_override("font_size", 13)
	hide()

func update_for(fish: Fishing) -> void:
	if not is_instance_valid(fish) or not fish.arcade:
		hide()
		signature = ""
		return
	show()
	var revealed := fish.timer >= (0.92 if fish.phase == Phase.WON else 0.54)
	var key := "%s/%s/%s/%s/%d" % [fish.phase, fish.difficulty, fish.mode, revealed if fish.phase in [Phase.WON, Phase.LOST] else false, fish.log_page]
	if key != signature:
		signature = key
		_rebuild(fish, revealed)
	var line := fish.caption()
	if ribbon.text != line:
		ribbon.text = line
	ribbon.visible = not line.is_empty()

func _box(at: Vector2, bounds: Vector2, color: Color) -> Panel:
	var panel := Panel.new()
	panel.position = at
	panel.size = bounds
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var box := StyleBoxFlat.new()
	box.bg_color = color
	box.border_color = Color8(105, 166, 165)
	box.set_border_width_all(1)
	box.set_corner_radius_all(7)
	panel.add_theme_stylebox_override("panel", box)
	content.add_child(panel)
	return panel

func _label(message: String, at: Vector2, bounds: Vector2, points: int, tint: Color, parent: Control, align := HORIZONTAL_ALIGNMENT_LEFT) -> Label:
	var label := Label.new()
	label.position = at
	label.size = bounds
	label.text = message
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	label.horizontal_alignment = align
	label.add_theme_color_override("font_color", tint)
	label.add_theme_font_size_override("font_size", points)
	parent.add_child(label)
	return label

func _btn(action_id: String, title: String, at: Vector2, bounds: Vector2, parent: Control, accent := false) -> Button:
	var button := Button.new()
	button.name = "Fishing_" + action_id
	button.position = at
	button.size = bounds
	button.text = title
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", 12)
	for state in ["normal", "hover", "pressed", "focus"]:
		var box := StyleBoxFlat.new()
		box.bg_color = Color8(41, 103, 94) if accent else Color8(43, 71, 82)
		if state == "hover":
			box.bg_color = box.bg_color.lightened(0.18)
		elif state == "pressed":
			box.bg_color = box.bg_color.darkened(0.24)
		box.border_color = Color8(155, 220, 195) if accent else Color8(96, 150, 160)
		box.set_corner_radius_all(5)
		box.set_border_width_all(1)
		button.add_theme_stylebox_override(state, box)
	button.pressed.connect(func() -> void: game.fishing_menu_action(action_id))
	parent.add_child(button)
	action_buttons[action_id] = button
	return button

func _rebuild(fish: Fishing, revealed: bool) -> void:
	for child in content.get_children():
		content.remove_child(child)
		child.queue_free()
	action_buttons.clear()
	match fish.phase:
		Phase.LOBBY:
			_lobby(fish)
		Phase.LOG:
			_log(fish)
		Phase.SUMMARY:
			_summary(fish)
		Phase.RANKS:
			_ranks(fish)
		Phase.WON:
			_result(fish, revealed)
		Phase.LOST:
			if revealed:
				_result(fish, true)
		_:
			var status := _box(Vector2(176, 8), Vector2(136, 29), Color8(18, 47, 58, 228))
			var text := "%d/%d마리 · %d/%d번" % [fish.catches, Fishing.CATCH_GOAL, fish.casts, Fishing.CAST_LIMIT] if fish.mode == "cup" else "%d마리  ·  자유 낚시" % fish.catches
			_label(text, Vector2(7, 5), Vector2(122, 18), 12, FOAM, status, HORIZONTAL_ALIGNMENT_CENTER)

func _lobby(fish: Fishing) -> void:
	var box := _box(Vector2(22, 15), Vector2(276, 210), Color8(19, 49, 59, 250))
	_label("호숫가 낚시", Vector2(14, 10), Vector2(248, 24), 22, FOAM, box)
	_label("색 칸에서 떼고, 입질이 오면 톡!", Vector2(15, 40), Vector2(244, 18), 12, MUTED, box)
	_btn("mode", "방식: " + ("기록 도전" if fish.mode == "cup" else "자유 낚시"), Vector2(14, 66), Vector2(119, 33), box)
	_btn("difficulty", "난이도: " + ("짜릿하게" if fish.difficulty == "hard" else "편하게"), Vector2(143, 66), Vector2(119, 33), box)
	var detail := "최대 5번으로 3마리! 덜 던지면 보너스." if fish.mode == "cup" else "횟수 제한 없이 물고기를 모아요."
	_label(detail, Vector2(15, 105), Vector2(248, 19), 12, MINT, box)
	_label("도감 %d/%d  ·  최고 %d점" % [fish.journal.size(), fish.fish_catalog().size(), fish.best], Vector2(15, 132), Vector2(152, 19), 11, MUTED, box)
	_btn("ranks", "순위표", Vector2(173, 127), Vector2(89, 26), box)
	_btn("exit", "나가기", Vector2(14, 166), Vector2(66, 29), box)
	_btn("log", "도감", Vector2(88, 166), Vector2(65, 29), box)
	_btn("start", "낚시 시작", Vector2(161, 166), Vector2(101, 29), box, true)

func _log(fish: Fishing) -> void:
	var box := _box(Vector2(20, 13), Vector2(280, 214), Color8(19, 49, 59, 250))
	_label("물고기 도감", Vector2(12, 8), Vector2(120, 22), 19, FOAM, box)
	_label("%d/%d종 발견" % [fish.journal.size(), fish.fish_catalog().size()], Vector2(139, 13), Vector2(128, 18), 11, MINT, box, HORIZONTAL_ALIGNMENT_RIGHT)
	var catalog := fish.fish_catalog()
	var max_pages := maxi(1, ceili(catalog.size() / 8.0))
	var page := clampi(fish.log_page, 0, max_pages - 1)
	var page_items := catalog.slice(page * 8, (page + 1) * 8)
	for i in page_items.size():
		var spec: Dictionary = page_items[i]
		var data: Dictionary = fish.journal.get(str(spec["id"]), {})
		var y := 38 + 16 * i
		var hue := Color(str(spec["color"])) if not data.is_empty() else Color8(140, 171, 176)
		var tex: Texture2D = null if data.is_empty() else Fishing.fish_texture(game.data, spec)
		if tex != null:
			var thumbnail := TextureRect.new()
			thumbnail.position = Vector2(10, y + 1)
			thumbnail.size = Vector2(14, 13)
			thumbnail.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
			thumbnail.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
			thumbnail.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
			thumbnail.mouse_filter = Control.MOUSE_FILTER_IGNORE
			box.add_child(thumbnail)
			thumbnail.texture = tex
		else:
			var swatch := ColorRect.new()
			swatch.position = Vector2(14, y + 5)
			swatch.size = Vector2(7, 7)
			swatch.color = hue
			swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
			box.add_child(swatch)
		_label(str(spec["name"]) if not data.is_empty() else "???", Vector2(27, y), Vector2(103, 15), 11, hue, box)
		var zone := str(spec.get("zone", ""))
		var depth := "40~70%" if zone == "small" else ("70~80%" if zone == "special" else "80~100%")
		_label(depth, Vector2(126, y), Vector2(57, 15), 10, MUTED, box)
		var tally := "%dcm · %d점" % [data["best_cm"], int(spec["score"])] if not data.is_empty() else "아직 못 만났어요"
		_label(tally, Vector2(178, y), Vector2(88, 15), 10, FOAM if not data.is_empty() else MUTED, box, HORIZONTAL_ALIGNMENT_RIGHT)
	_btn("log_prev", "◀", Vector2(13, 177), Vector2(30, 27), box).disabled = page == 0
	_label("%d / %d" % [page + 1, max_pages], Vector2(48, 181), Vector2(43, 18), 11, FOAM, box, HORIZONTAL_ALIGNMENT_CENTER)
	_btn("log_next", "▶", Vector2(97, 177), Vector2(30, 27), box).disabled = page + 1 == max_pages
	_btn("back", "돌아가기", Vector2(184, 177), Vector2(82, 27), box, true)

func _result(fish: Fishing, revealed: bool) -> void:
	var won := fish.phase == Phase.WON
	var caught := fish.last_catch
	if won:
		var title := _label("낚았다!", Vector2(16, 85), Vector2(288, 36), 28, GOLD, content, HORIZONTAL_ALIGNMENT_CENTER)
		title.add_theme_color_override("font_outline_color", Color8(22, 44, 53))
		title.add_theme_constant_override("outline_size", 10)
		if not revealed:
			return
	var box := _box(Vector2(48, 144), Vector2(224, 86), Color8(20, 48, 60, 247))
	var label := fish.result_reason
	var detail := "색 칸에서 떼어 다시 던져요" if fish.hooked == null else "다시 던져 볼까요?"
	var tint := Color8(255, 191, 147)
	if won:
		label = "%s  %dcm" % [fish.hooked.species.get("name", "물고기"), int(caught.get("cm", 0))]
		tint = GOLD if fish.hooked.species.get("zone") == "special" else MINT
		detail = "+%d점" % caught.get("score", 0)
		if fish.mode == "cup":
			detail += "  ·  누적 %d점" % fish.points
		if caught.get("new", false):
			detail += "  ·  도감 등록!"
	_label(label, Vector2(8, 4), Vector2(208, 22), 15, tint, box, HORIZONTAL_ALIGNMENT_CENTER)
	_label(detail, Vector2(8, 25), Vector2(208, 17), 11, FOAM, box, HORIZONTAL_ALIGNMENT_CENTER)
	_btn("next", "결과 보기" if fish.round_ended() else "다시 던지기", Vector2(47, 48), Vector2(130, 28), box, true)

func _summary(fish: Fishing) -> void:
	var box := _box(Vector2(25, 21), Vector2(270, 200), Color8(19, 49, 59, 252))
	_label("새 최고 기록!" if fish.new_best else "기록 도전 결과", Vector2(14, 9), Vector2(242, 25), 20, GOLD, box)
	_label("총 %d점  ·  %d마리 / %d번 던짐" % [fish.total_score(), fish.catches, fish.casts], Vector2(15, 42), Vector2(240, 22), 14, FOAM, box)
	_label("물고기 %d점  +  덜 던진 보너스 %d점" % [fish.points, fish.cast_bonus()], Vector2(15, 71), Vector2(240, 18), 12, MINT, box)
	_label("3마리를 채우면 남은 던지기마다 +%d점" % Fishing.CAST_BONUS, Vector2(15, 99), Vector2(240, 17), 11, MUTED, box)
	_btn("exit", "나가기", Vector2(12, 153), Vector2(56, 30), box)
	_btn("log", "도감", Vector2(73, 153), Vector2(48, 30), box)
	_btn("ranks", "순위표", Vector2(126, 153), Vector2(53, 30), box)
	_btn("lobby", "다시 준비", Vector2(184, 153), Vector2(75, 30), box, true)

func _ranks(fish: Fishing) -> void:
	var box := _box(Vector2(25, 18), Vector2(270, 204), Color8(19, 49, 59, 252))
	_label("이 기기의 순위표", Vector2(14, 8), Vector2(240, 25), 20, GOLD, box)
	_label("난이도: " + ("짜릿하게" if fish.difficulty == "hard" else "편하게"), Vector2(15, 41), Vector2(240, 18), 11, MINT, box)
	for i in mini(5, fish.board.size()):
		var row: Dictionary = fish.board[i]
		var kid: Dictionary = game.data.characters.get(str(row.get("player", "")), {})
		var who := str(kid.get("name", "친구"))
		_label("%d위    %s    %d점" % [i + 1, who, int(row["score"])], Vector2(15, 65 + 17 * i), Vector2(164, 16), 11, FOAM, box)
		_label("%d마리 / %d번" % [int(row["fish"]), int(row["casts"])], Vector2(176, 65 + 17 * i), Vector2(78, 16), 10, MUTED, box, HORIZONTAL_ALIGNMENT_RIGHT)
	if fish.board.is_empty():
		_label("아직 저장된 기록이 없어요.", Vector2(15, 67), Vector2(240, 18), 11, MUTED, box)
	_btn("back", "돌아가기", Vector2(169, 163), Vector2(86, 29), box, true)

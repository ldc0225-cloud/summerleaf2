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
	var revealed := fish.timer >= 0.54
	var key := "%s/%s/%s/%s" % [fish.phase, fish.difficulty, fish.mode, revealed if fish.phase in [Phase.WON, Phase.LOST] else false]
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
		Phase.WON, Phase.LOST:
			if revealed:
				_result(fish)
		_:
			var status := _box(Vector2(176, 8), Vector2(136, 29), Color8(18, 47, 58, 228))
			var text := "%d/%d번  ·  %d점" % [fish.casts, Fishing.CAST_LIMIT, fish.points] if fish.mode == "cup" else "%d마리  ·  자유 낚시" % fish.catches
			_label(text, Vector2(7, 5), Vector2(122, 18), 12, FOAM, status, HORIZONTAL_ALIGNMENT_CENTER)

func _lobby(fish: Fishing) -> void:
	var box := _box(Vector2(22, 22), Vector2(276, 196), Color8(19, 49, 59, 250))
	_label("호숫가 낚시", Vector2(14, 10), Vector2(248, 24), 22, FOAM, box)
	_label("찌가 쏙! 톡톡 감고, 몸부림치면 잠깐 쉬어요.", Vector2(15, 40), Vector2(244, 18), 12, MUTED, box)
	_btn("mode", "방식: " + ("5번 도전" if fish.mode == "cup" else "자유 낚시"), Vector2(14, 66), Vector2(119, 33), box)
	_btn("difficulty", "난이도: " + ("짜릿하게" if fish.difficulty == "hard" else "편하게"), Vector2(143, 66), Vector2(119, 33), box)
	var detail := "5번 던져 최고 기록에 도전!" if fish.mode == "cup" else "횟수 제한 없이 물고기를 모아요."
	_label(detail, Vector2(15, 105), Vector2(248, 19), 12, MINT, box)
	_label("도감 %d/%d  ·  5번 도전 최고 %d점" % [fish.journal.size(), fish.fish_catalog().size(), fish.best], Vector2(15, 128), Vector2(248, 18), 11, MUTED, box)
	_btn("exit", "나가기", Vector2(14, 155), Vector2(66, 29), box)
	_btn("log", "도감", Vector2(88, 155), Vector2(65, 29), box)
	_btn("start", "낚시 시작", Vector2(161, 155), Vector2(101, 29), box, true)

func _log(fish: Fishing) -> void:
	var box := _box(Vector2(20, 16), Vector2(280, 207), Color8(19, 49, 59, 250))
	_label("물고기 도감", Vector2(12, 8), Vector2(254, 22), 19, FOAM, box)
	_label("%d/%d종 발견" % [fish.journal.size(), fish.fish_catalog().size()], Vector2(139, 13), Vector2(128, 18), 11, MINT, box, HORIZONTAL_ALIGNMENT_RIGHT)
	var i := 0
	for spec in fish.fish_catalog():
		var data: Dictionary = fish.journal.get(str(spec["id"]), {})
		var y := 38 + 16 * i
		var hue := Color(str(spec["color"])) if not data.is_empty() else Color8(99, 137, 145)
		var swatch := ColorRect.new()
		swatch.position = Vector2(14, y + 5)
		swatch.size = Vector2(7, 7)
		swatch.color = hue
		swatch.mouse_filter = Control.MOUSE_FILTER_IGNORE
		box.add_child(swatch)
		_label(str(spec["name"]) if not data.is_empty() else "???", Vector2(29, y), Vector2(76, 15), 11, hue, box)
		var spots := Fishing.fishing_spots(spec)
		var spot := "가까이" if spots == [0] else ("멀리" if spots == [2] else ("가운데" if spots == [1] else ("가까이·가운데" if spots.has(0) else "가운데·멀리")))
		_label(spot, Vector2(109, y), Vector2(83, 15), 10, MUTED, box)
		var tally := "%d마리 / %dcm" % [data["count"], data["best_cm"]] if not data.is_empty() else "아직 못 만났어요"
		_label(tally, Vector2(189, y), Vector2(78, 15), 10, FOAM if not data.is_empty() else MUTED, box, HORIZONTAL_ALIGNMENT_RIGHT)
		i += 1
	_btn("back", "돌아가기", Vector2(186, 170), Vector2(80, 27), box, true)

func _result(fish: Fishing) -> void:
	var won := fish.phase == Phase.WON
	var box := _box(Vector2(74, 129), Vector2(234, 99), Color8(20, 48, 60, 247))
	var title := fish.result_reason
	var detail := "다시 던져 볼까요?"
	var tint := Color8(255, 191, 147)
	if won:
		var caught: Dictionary = fish.last_catch
		var name := str(fish.hooked.species.get("name", "물고기"))
		title = "%s  %dcm!" % [name, int(caught.get("cm", 0))]
		tint = GOLD if fish.hooked.species.get("rarity") == "rare" else MINT
		detail = "도감에 처음 등록!" if caught.get("new", false) else "물고기를 다시 놓아줬어요"
		if fish.mode == "cup":
			detail = "+%d점  ·  총 %d점" % [caught.get("score", 0), fish.points]
			if caught.get("new", false):
				detail += "  ·  도감 등록!"
	_label(title, Vector2(11, 7), Vector2(212, 23), 17, tint, box)
	_label(detail, Vector2(11, 33), Vector2(212, 18), 11, FOAM, box)
	var last := fish.mode == "cup" and fish.casts >= Fishing.CAST_LIMIT
	_btn("next", "결과 보기" if last else "다시 던지기", Vector2(120, 59), Vector2(103, 29), box, true)

func _summary(fish: Fishing) -> void:
	var box := _box(Vector2(25, 23), Vector2(270, 198), Color8(19, 49, 59, 252))
	_label("새 최고 기록!" if fish.new_best else "5번 도전 결과", Vector2(14, 8), Vector2(243, 25), 20, GOLD, box)
	_label("%d점  ·  %d마리  ·  %d종" % [fish.points, fish.catches, fish.distinct.size()], Vector2(15, 40), Vector2(240, 20), 14, FOAM, box)
	_label("이 기기의 기록 · " + ("짜릿하게" if fish.difficulty == "hard" else "편하게"), Vector2(15, 68), Vector2(240, 18), 11, MINT, box)
	for i in mini(3, fish.board.size()):
		var row: Dictionary = fish.board[i]
		var kid: Dictionary = game.data.characters.get(str(row.get("player", "")), {})
		var who := str(kid.get("name", "친구"))
		_label("%d위   %s   %d점" % [i + 1, who, int(row["score"])], Vector2(16, 90 + 17 * i), Vector2(238, 16), 11, FOAM, box)
	if fish.board.is_empty():
		_label("아직 저장된 점수가 없어요.", Vector2(16, 91), Vector2(238, 18), 11, MUTED, box)
	_btn("exit", "나가기", Vector2(14, 156), Vector2(67, 29), box)
	_btn("log", "도감", Vector2(89, 156), Vector2(63, 29), box)
	_btn("lobby", "다시 준비", Vector2(160, 156), Vector2(96, 29), box, true)

extends Control
## Field-hosted racing menu and the original solo time trial.
const Session := preload("res://runtime/race_session.gd")
const RaceView := preload("res://runtime/race_view.gd")
const Legacy := preload("res://runtime/legacy_data.gd")
enum Page { MAIN, CHARACTER, TRACK, LAPS, DIFFICULTY, CONFIRM, RECORDS, OPTIONS, RUN, FINISH, QUIT }
var game
var page := Page.MAIN
var selection := 0
var entries: Array[String] = []
var roster: Array[String] = []
var courses: Array[String] = []
var course_names: Dictionary = {}
var lap_options: Array[int] = []
var character := ""
var versus := false
var pick_slot := 0
var selected: Array[String] = []
var difficulty := "normal"
var quality := "medium"
var show_minimap := true
var options_from_run := false
const QUALITY := ["high", "medium", "low", "lowest"]
const QUALITY_NAMES := ["높음", "중간", "낮음", "최저"]
const DIFFICULTIES := ["easy", "normal", "hard"]
var course := ""
var laps := 1
var return_map := "bg_jjangpu"
var return_at := Vector2(850, 2310)
var exit_event := true
var session: Session
var race_view: RaceView
var best := false
var board := PanelContainer.new()
var heading := Label.new()
var rows: Array[Button] = []
var banner := Label.new()
var stop: Button
var closing := false
var stored := false

func setup(host, map_id: String, params: Dictionary) -> bool:
	game = host
	var cfg: Dictionary = game.data.racing_config(map_id)
	if cfg.is_empty():
		return false
	var next := str(params.get("return_map", cfg.get("exit_map", "bg_jjangpu")))
	if game.data.maps.has(next):
		return_map = next
	var fallback := Legacy.vec(cfg.get("exit_pos"), Vector2(850, 2310))
	return_at = Legacy.vec(params.get("return_pos"), fallback)
	exit_event = return_map == "bg_jjangpu" and return_at == Vector2(850, 2310)
	for item in cfg.get("map_pick", []):
		if not item is Dictionary:
			continue
		var candidates: Array = [str(item.get("id", ""))]
		candidates.append_array(item.get("aliases", []))
		for id in candidates:
			if game.data.racing_config(id).is_empty() or courses.has(id):
				continue
			courses.append(id)
			var authored := str(item.get("label", ""))
			course_names[id] = authored if not authored.is_empty() else "서킷 %02d" % courses.size()
			break
	if not courses.has(map_id):
		courses.push_front(map_id)
		course_names[map_id] = "기본 서킷"
	for id in cfg.get("char_pick", []):
		if game.data.characters.has(id) and not roster.has(id):
			roster.append(id)
	if roster.is_empty():
		roster.append(str(game.player.actor_id))
	for n in cfg.get("lap_options", [1, 3, 5, 7]):
		if int(n) > 0 and not lap_options.has(int(n)):
			lap_options.append(int(n))
	if lap_options.is_empty():
		lap_options.append(1)
	course = map_id
	difficulty = str(game.save_data.get("racing_difficulty", cfg.get("difficulty_default", "normal")))
	if difficulty not in DIFFICULTIES:
		difficulty = "normal"
	quality = str(game.save_data.get("racing_mode7_quality", cfg.get("mode7_quality", "medium")))
	if quality not in QUALITY:
		quality = "medium"
	show_minimap = bool(game.save_data.get("racing_minimap_enabled", true))
	character = str(game.player.actor_id) if roster.has(str(game.player.actor_id)) else roster[0]
	laps = int(cfg.get("laps", 3)) if lap_options.has(int(cfg.get("laps", 3))) else lap_options[0]
	size = Vector2(320, 240)
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build_ui()
	_open(Page.MAIN)
	return true

func _build_ui() -> void:
	var font: Font = game.ui.ui_font
	board.z_index = 3
	board.position = Vector2(58, 30)
	board.custom_minimum_size = Vector2(204, 0)
	game.ui._panel(board, Color("#161d35f5"))
	add_child(board)
	var stack := VBoxContainer.new()
	stack.add_theme_constant_override("separation", 2)
	board.add_child(stack)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	heading.add_theme_font_override("font", font)
	heading.add_theme_font_size_override("font_size", 13)
	stack.add_child(heading)
	for i in 12:
		var item: Button = game.ui._button("")
		item.add_theme_font_override("font", font)
		item.add_theme_font_size_override("font_size", 12)
		item.custom_minimum_size.y = 18
		for style in ["normal", "hover", "pressed"]:
			var box: StyleBox = item.get_theme_stylebox(style).duplicate()
			box.content_margin_top = 1
			box.content_margin_bottom = 1
			item.add_theme_stylebox_override(style, box)
		item.pressed.connect(func() -> void: choose(i))
		rows.append(item)
		stack.add_child(item)
	banner.position = Vector2(74, 7)
	banner.size = Vector2(210, 24)
	banner.z_index = 2
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	banner.add_theme_font_override("font", font)
	banner.add_theme_font_size_override("font_size", 14)
	banner.add_theme_constant_override("outline_size", 4)
	banner.add_theme_color_override("font_outline_color", Color("#20233a"))
	add_child(banner)
	stop = _on_screen_button("옵션", Vector2(8, 8), func() -> void: _open_options(true))

func _on_screen_button(label: String, at: Vector2, action: Callable) -> Button:
	var item: Button = game.ui._button(label)
	item.position = at
	item.custom_minimum_size = Vector2(39, 24)
	item.z_index = 2
	item.add_theme_font_override("font", game.ui.ui_font)
	item.add_theme_font_size_override("font_size", 12)
	item.pressed.connect(action)
	add_child(item)
	return item

func _char_label(id: String) -> String:
	var info: Dictionary = game.data.characters.get(id, {})
	return str(info.get("display_name", info.get("name", id)))

func _choices() -> Array[String]:
	var options := roster.duplicate()
	for i in mini(pick_slot, selected.size()):
		options.erase(selected[i])
	return options

func _new_pick(compete: bool) -> void:
	versus = compete
	selected.clear()
	pick_slot = 0
	_open(Page.CHARACTER, maxi(0, roster.find(character)))

func _result_text() -> String:
	if session == null:
		return ""
	if versus:
		var rank := session.place(0)
		var names: Dictionary = session.config.get("ceremony_rank_msg", {})
		return str(names.get(str(rank), "경기 종료")) if session.winner == 0 else "%s 우승! · %d등" % [_char_label(session.ids[session.winner]), rank]
	return ("신기록! " if best else "골인! ") + str(session.record().get("time_str", ""))

func _open(next: Page, default := 0) -> void:
	page = next
	selection = default
	entries.clear()
	match page:
		Page.MAIN:
			heading.text = "자벌레 레이싱"
			entries.assign(["혼자하기 (기록)", "여럿이하기 (경쟁)", "기록 보기", "옵션", "나가기"])
		Page.CHARACTER:
			heading.text = ["캐릭터 고르기", "A 차선 상대 고르기", "C 차선 상대 고르기"][pick_slot]
			for id in _choices():
				entries.append(_char_label(id))
			entries.append("뒤로")
		Page.TRACK:
			heading.text = "서킷 고르기"
			for id in courses:
				entries.append(str(course_names[id]))
			entries.append("뒤로")
		Page.LAPS:
			heading.text = "몇 바퀴 달릴까요?"
			for n in lap_options:
				entries.append("%d 바퀴" % n)
			entries.append("뒤로")
		Page.DIFFICULTY:
			heading.text = "난이도 고르기"
			var labels: Dictionary = game.data.racing_settings.get("difficulty", {})
			for option in DIFFICULTIES:
				entries.append(str(labels.get(option, {}).get("label", option)))
			entries.append("뒤로")
		Page.CONFIRM:
			heading.text = "%s · %d 바퀴" % [str(course_names[course]), laps]
			entries.assign(["출발!", "뒤로"])
		Page.RECORDS:
			heading.text = "서킷별 최고 기록"
			entries.assign(["뒤로"])
			var table: Dictionary = game.save_data.get("racing_records", {})
			for id in courses:
				for n in lap_options:
					var row: Dictionary = table.get("%s:%d" % [id, n], {})
					if not row.is_empty():
						entries.append("%s %d바퀴 · %s" % [course_names[id], n, row.get("time_str", "")])
		Page.OPTIONS:
			heading.text = "레이싱 옵션"
			entries.assign(["미니맵: " + ("켬" if show_minimap else "끔"),
				"해상도: " + QUALITY_NAMES[QUALITY.find(quality)]])
			if options_from_run:
				entries.append("경기 중지")
			entries.append("뒤로")
		Page.FINISH:
			heading.text = _result_text()
			entries.assign(["메뉴로", "나가기"])
		Page.QUIT:
			heading.text = "레이스를 그만할까요?"
			entries.assign(["계속 달리기", "그만두기"])
		Page.RUN:
			pass
	selection = clampi(selection, 0, maxi(0, entries.size() - 1))
	_sync_menu()

func _sync_menu() -> void:
	board.visible = page != Page.RUN and not closing
	var running := page == Page.RUN and not closing
	banner.visible = running
	stop.visible = running
	for i in rows.size():
		var item := rows[i]
		item.visible = i < entries.size()
		if item.visible:
			item.text = ("▶  " if i == selection else "") + entries[i]
			item.disabled = page == Page.RECORDS and i > 0
	board.reset_size()

func choose(index: int) -> void:
	if closing or index < 0 or index >= entries.size():
		return
	match page:
		Page.MAIN:
			match index:
				0: _new_pick(false)
				1:
					if roster.size() >= 3:
						_new_pick(true)
				2: _open(Page.RECORDS)
				3: _open_options(false)
				4: game.finish_racing()
		Page.CHARACTER:
			var options := _choices()
			if index == options.size():
				back()
			else:
				if selected.size() <= pick_slot:
					selected.append(options[index])
				else:
					selected[pick_slot] = options[index]
					selected.resize(pick_slot + 1)
				if pick_slot == 0:
					character = selected[0]
				if versus and pick_slot < 2:
					pick_slot += 1
					_open(Page.CHARACTER)
				else:
					_open(Page.TRACK, maxi(0, courses.find(course)))
		Page.TRACK:
			if index == courses.size():
				back()
			else:
				course = courses[index]
				_open(Page.LAPS, maxi(0, lap_options.find(laps)))
		Page.LAPS:
			if index == lap_options.size():
				back()
			else:
				laps = lap_options[index]
				_open(Page.DIFFICULTY, maxi(0, DIFFICULTIES.find(difficulty))) if versus else _open(Page.CONFIRM)
		Page.DIFFICULTY:
			if index == DIFFICULTIES.size():
				back()
			else:
				difficulty = DIFFICULTIES[index]
				game.save_data["racing_difficulty"] = difficulty
				_open(Page.CONFIRM)
		Page.CONFIRM:
			if index == 0:
				_start_run()
			else:
				back()
		Page.RECORDS:
			if index == 0:
				_open(Page.MAIN)
		Page.OPTIONS:
			match index:
				0:
					show_minimap = not show_minimap
					_store_options()
					_open(Page.OPTIONS, index)
				1:
					quality = QUALITY[(QUALITY.find(quality) + 1) % QUALITY.size()]
					_store_options()
					_open(Page.OPTIONS, index)
				2:
					if options_from_run:
						_open(Page.QUIT)
					else:
						back()
				3: back()
		Page.FINISH:
			if index == 0:
				_clear_run()
				_open(Page.MAIN)
			else:
				game.finish_racing()
		Page.QUIT:
			if index == 0:
				_open(Page.RUN)
			else:
				game.finish_racing()

func back() -> void:
	if closing:
		return
	game.play_sfx("ui_close")
	match page:
		Page.MAIN: game.finish_racing()
		Page.CHARACTER:
			if pick_slot > 0:
				pick_slot -= 1
				_open(Page.CHARACTER)
			else:
				_open(Page.MAIN)
		Page.RECORDS: _open(Page.MAIN)
		Page.OPTIONS: _open(Page.RUN if options_from_run else Page.MAIN)
		Page.TRACK: _open(Page.CHARACTER, maxi(0, _choices().find(selected[pick_slot])))
		Page.LAPS: _open(Page.TRACK, maxi(0, courses.find(course)))
		Page.DIFFICULTY: _open(Page.LAPS, maxi(0, lap_options.find(laps)))
		Page.CONFIRM:
			if versus:
				_open(Page.DIFFICULTY, maxi(0, DIFFICULTIES.find(difficulty)))
			else:
				_open(Page.LAPS, maxi(0, lap_options.find(laps)))
		Page.FINISH:
			_clear_run()
			_open(Page.MAIN)
		Page.RUN:
			if session.state in [Session.State.COUNTDOWN, Session.State.RACING]:
				_open(Page.QUIT)
		Page.QUIT: _open(Page.RUN)

func _open_options(active_run: bool) -> void:
	options_from_run = active_run
	_open(Page.OPTIONS)

func _apply_display() -> void:
	if not is_instance_valid(race_view):
		return
	var key := "mode7_quality_scales_android" if OS.has_feature("android") else "mode7_quality_scales"
	var scales: Dictionary = session.config.get(key, {"medium": 0.72, "low": 0.5, "lowest": 0.35})
	race_view.display_options(float(scales.get(quality, 1.0)), show_minimap)

func _store_options() -> void:
	game.save_data["racing_minimap_enabled"] = show_minimap
	game.save_data["racing_mode7_quality"] = quality
	game.persist_racing()
	_apply_display()

func _start_run() -> void:
	var cfg: Dictionary = game.data.racing_config(course)
	var row: Dictionary = game.data.maps[course]
	var map: Texture2D = game.data.texture("images/bg/" + str(row.get("bg_img", "")))
	var trial := Session.new()
	if not trial.configure(course, cfg, selected, laps, game.data.racing_settings, difficulty) or map == null:
		game.notify("이 서킷을 읽을 수 없어요.")
		return
	_clear_run()
	var view := RaceView.new()
	add_child(view)
	move_child(view, 0)
	if not view.setup(game.data, cfg, trial.path, map, trial.riders, trial.ids, trial.extras, row):
		view.queue_free()
		game.notify("레이스 화면을 준비하지 못했어요.")
		return
	race_view = view
	session = trial
	if trial.extras != null:
		trial.extras.sound_requested.connect(game.play_sfx)
	_apply_display()
	game.set_field_rendering(false)
	stored = false
	best = false
	_open(Page.RUN)
	_update_banner()

func _clear_run() -> void:
	if is_instance_valid(race_view):
		race_view.hide()
		race_view.queue_free()
		race_view = null
	session = null
	game.set_field_rendering(true)

func tick(dt: float) -> void:
	if (page != Page.RUN and not (page == Page.OPTIONS and options_from_run)) or session == null or closing:
		return
	var old_state := session.state
	session.tick(dt)
	if old_state != session.state:
		if session.state == Session.State.RACING:
			game.play_sfx("game_start")
		elif session.state == Session.State.CEREMONY:
			game.play_sfx("game_finish" if session.winner == 0 else "game_try_again")
	race_view.show_tick(dt, session.state in [Session.State.CEREMONY, Session.State.RESULTS])
	_update_banner()
	if not stored and not versus and session.winner >= 0:
		stored = true
		best = game.store_race_record(session.record())
	if session.state == Session.State.RESULTS:
		_open(Page.FINISH)

func _update_banner() -> void:
	var text := ""
	match session.state:
		Session.State.COUNTDOWN:
			text = "출발까지 %d" % maxi(1, ceili(session.countdown))
		Session.State.RACING:
			var seconds := session.elapsed
			text = "%d / %d 바퀴    %d:%05.2f" % [session.riders[0].lap + 1, session.laps, floori(seconds / 60.0), fposmod(seconds, 60.0)]
			if versus:
				text += "    %d등" % session.place(0)
			if seconds < 4.0:
				text += "\n왼쪽·오른쪽 코스를 터치해요"
			if session.extras != null:
				if session.extras.ai_push_rider != null:
					text += "\n옆에서 밀려고 해!"
				elif session.extras.push_notice_left > 0.0:
					text += "\n" + session.extras.push_notice
				elif session.extras.message_time > 0.0:
					text += "\n" + session.extras.message
		_:
			text = _result_text()
	if banner.text != text:
		banner.text = text


func steer(direction: int) -> void:
	if page == Page.RUN and session != null and not closing:
		session.steer(direction)

func input_event(event: InputEvent) -> void:
	if closing:
		return
	if event.is_action_pressed("menu", false) or event.is_action_pressed("jump", false):
		back()
	elif page == Page.RUN:
		if event.is_action_pressed("go_left", false):
			steer(-1)
		elif event.is_action_pressed("go_right", false):
			steer(1)
		elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
			if absf(event.position.x - 160.0) > 14.0:
				steer(-1 if event.position.x < 160.0 else 1)
	elif event.is_action_pressed("confirm", false):
		choose(selection)
	elif page != Page.RECORDS and not entries.is_empty():
		if event.is_action_pressed("go_up", true):
			selection = posmod(selection - 1, entries.size())
			_sync_menu()
		elif event.is_action_pressed("go_down", true):
			selection = posmod(selection + 1, entries.size())
			_sync_menu()

func prepare_exit() -> void:
	closing = true
	_sync_menu()

func restore_field() -> void:
	_clear_run()
	hide()

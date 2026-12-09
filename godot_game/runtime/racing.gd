extends Control
## Field-hosted racing menu and the original solo time trial.
const Session := preload("res://runtime/race_session.gd")
const RaceView := preload("res://runtime/race_view.gd")
const Legacy := preload("res://runtime/legacy_data.gd")
enum Page { MAIN, CHARACTER, TRACK, LAPS, CONFIRM, RECORDS, RUN, FINISH, QUIT }
var game
var page := Page.MAIN
var selection := 0
var entries: Array[String] = []
var roster: Array[String] = []
var courses: Array[String] = []
var course_names: Dictionary = {}
var lap_options: Array[int] = []
var character := ""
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
var left: Button
var right: Button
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
	banner.position = Vector2(6, 7)
	banner.size = Vector2(210, 24)
	banner.z_index = 2
	banner.mouse_filter = Control.MOUSE_FILTER_IGNORE
	banner.add_theme_font_override("font", font)
	banner.add_theme_font_size_override("font_size", 14)
	banner.add_theme_constant_override("outline_size", 4)
	banner.add_theme_color_override("font_outline_color", Color("#20233a"))
	add_child(banner)
	left = _on_screen_button("◀", Vector2(104, 205), func() -> void: steer(-1))
	right = _on_screen_button("▶", Vector2(174, 205), func() -> void: steer(1))
	stop = _on_screen_button("그만두기", Vector2(9, 207), func() -> void: back())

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

func _open(next: Page, default := 0) -> void:
	page = next
	selection = default
	entries.clear()
	match page:
		Page.MAIN:
			heading.text = "자벌레 레이싱"
			entries.assign(["혼자하기 (기록)", "기록 보기", "나가기"])
		Page.CHARACTER:
			heading.text = "캐릭터 고르기"
			for id in roster:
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
		Page.FINISH:
			heading.text = ("신기록! " if best else "골인! ") + str(session.record().get("time_str", ""))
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
	left.visible = running
	right.visible = running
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
				0: _open(Page.CHARACTER, maxi(0, roster.find(character)))
				1: _open(Page.RECORDS)
				2: game.finish_racing()
		Page.CHARACTER:
			if index == roster.size():
				back()
			else:
				character = roster[index]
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
				_open(Page.CONFIRM)
		Page.CONFIRM:
			if index == 0:
				_start_run()
			else:
				back()
		Page.RECORDS:
			if index == 0:
				_open(Page.MAIN)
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
	match page:
		Page.MAIN: game.finish_racing()
		Page.CHARACTER, Page.RECORDS: _open(Page.MAIN)
		Page.TRACK: _open(Page.CHARACTER, maxi(0, roster.find(character)))
		Page.LAPS: _open(Page.TRACK, maxi(0, courses.find(course)))
		Page.CONFIRM: _open(Page.LAPS, maxi(0, lap_options.find(laps)))
		Page.FINISH:
			_clear_run()
			_open(Page.MAIN)
		Page.RUN:
			if session.state in [Session.State.COUNTDOWN, Session.State.RACING]:
				_open(Page.QUIT)
		Page.QUIT: _open(Page.RUN)

func _start_run() -> void:
	var cfg: Dictionary = game.data.racing_config(course)
	var row: Dictionary = game.data.maps[course]
	var map: Texture2D = game.data.texture("images/bg/" + str(row.get("bg_img", "")))
	var trial := Session.new()
	if not trial.configure(course, cfg, [character], laps) or map == null:
		game.notify("이 서킷을 읽을 수 없어요.")
		return
	_clear_run()
	var view := RaceView.new()
	add_child(view)
	move_child(view, 0)
	if not view.setup(game.data, cfg, trial.path, map, trial.riders, trial.ids):
		view.queue_free()
		game.notify("레이스 화면을 준비하지 못했어요.")
		return
	race_view = view
	session = trial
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
	if page != Page.RUN or session == null or closing:
		return
	session.tick(dt)
	race_view.show_tick(dt, session.state in [Session.State.CEREMONY, Session.State.RESULTS])
	_update_banner()
	if not stored and session.winner >= 0:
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
		_:
			text = ("신기록! " if best else "골인! ") + str(session.record().get("time_str", ""))
	if banner.text != text:
		banner.text = text
	var can_steer := session.state == Session.State.RACING
	left.disabled = not can_steer
	right.disabled = not can_steer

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

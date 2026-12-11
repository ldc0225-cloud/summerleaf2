extends Node2D
## Screen-space baseball presentation. Input, scoring, and turn state stay in
## the activity; this overlay only reads them and never consumes a tap.
const Ball := preload("res://runtime/baseball.gd")
const Rules := preload("res://runtime/baseball_rules.gd")
const St := Ball.State
const MENU := Ball.Menu
const FRAME := Rect2(0, 0, 320, 240)
const INK := Color8(240, 248, 255)
const TITLE := Color8(255, 248, 210)
const HINT := Color8(207, 223, 245)
const GOLD := Color8(255, 220, 120)

var game
var font: Font
var logo: Font
var activity: Ball
var panel := ""
var portrait_key := ""
var portraits: Array[Dictionary] = []
var track := StyleBoxFlat.new()
var hit_line := TextLine.new()
var hit_line_key := ""
var hit_ink := Rect2()

func setup(host, body: Font) -> void:
	game = host
	font = body
	logo = game.data.font("fonts/Pinkfong Baby Shark Font_ Bold.ttf")
	track.bg_color = Color8(40, 48, 60)
	track.set_corner_radius_all(4)
	hide()

func update_for(current: Ball, active: bool) -> void:
	activity = current
	var next := ""
	if active and is_instance_valid(current):
		match current.state:
			St.AIM: next = "aim"
			St.POWER, St.CONFIRM: next = "power"
			St.RESULT: next = "hit"
			St.MATCH_END, St.DEMO_END: next = "final"
			St.RECORD: next = "ranks"
			St.MENU:
				if current.menu == MENU.RECORDS:
					next = "ranks"
	if panel != next and next != "final":
		portrait_key = ""
		portraits.clear()
	panel = next
	visible = not panel.is_empty()
	if visible:
		queue_redraw()

func hides_footer() -> bool:
	return panel in ["aim", "power", "hit", "final", "ranks"]

func timer_left() -> float:
	return maxf(0.0, activity.rules.num("gauge_time_limit_sec", 5.0) - activity.elapsed)

func _text(message: String, center_x: float, top: float, px: int, tint: Color, face: Font = null,
		limit: float = 306.0) -> void:
	if message.is_empty():
		return
	var chosen := font if face == null else face
	var px_fit := px
	var width := chosen.get_string_size(message, HORIZONTAL_ALIGNMENT_LEFT, -1, px_fit).x
	if width > limit:
		px_fit = maxi(8, floori(px * limit / width))
		width = chosen.get_string_size(message, HORIZONTAL_ALIGNMENT_LEFT, -1, px_fit).x
	draw_string(chosen, Vector2(roundf(center_x - width * 0.5), top + chosen.get_ascent(px_fit)),
		message, HORIZONTAL_ALIGNMENT_LEFT, -1, px_fit, tint)

func _timer(center_x: float, top: float) -> void:
	if activity.rules.num("gauge_time_limit_sec", 5.0) <= 0:
		return
	var remaining := timer_left()
	_text("%.1fs" % remaining, center_x, top, 11, GOLD if remaining <= 1.5 else HINT)

func _aim() -> void:
	var center := Vector2(64, 173)
	var radius := 48.0
	var half_angle := deg_to_rad(activity.rules.num("fan_half_deg", 22.0))
	var arrow := center + Vector2.from_angle(deg_to_rad(activity.angle)) * (radius * 0.78)
	draw_arc(center, radius, -half_angle, half_angle, 22, Color8(80, 100, 130), 3.0, true)
	draw_line(center, arrow, Color8(255, 220, 80), 3.0, true)
	draw_circle(arrow, 5.0, Color8(255, 240, 120), true, -1.0, true)
	_text("방향 · 화면 터치!", center.x, 197, 11, INK, null, 122.0)
	_timer(center.x, 214)

func _band(bounds: Rect2, start: float, end: float, tint: Color) -> void:
	var x := clampf(start, 0.0, 1.0) * bounds.size.x
	var width := clampf(end, 0.0, 1.0) * bounds.size.x - x
	if width > 0.0:
		draw_rect(Rect2(bounds.position + Vector2(x, 0), Vector2(width, bounds.size.y)), tint)

func _power() -> void:
	var bounds := Rect2(36, 197, 248, 14)
	draw_style_box(track, bounds)
	var sweet := activity.rules.sweet_width()
	var hard := activity.rules.power_width()
	var trap := activity.rules.trap_width()
	_band(bounds, 0.5 - sweet - trap, 0.5 - sweet, Color8(200, 58, 58))
	_band(bounds, 0.5 + sweet, 0.5 + sweet + trap, Color8(200, 58, 58))
	_band(bounds, 0.5 - sweet, 0.5 + sweet, Color8(60, 200, 60))
	_band(bounds, 0.5 - hard, 0.5 + hard, Color8(60, 120, 200))
	var x := bounds.position.x + clampf(activity.marker, 0.0, 1.0) * bounds.size.x
	draw_line(Vector2(x, bounds.position.y - 4), Vector2(x, bounds.end.y + 4), Color8(255, 200, 90), 3.0)
	var locked := activity.state == St.CONFIRM
	_text("파워 확정!" if locked else "파워 · 화면 터치! (빨강=빗맞음)", 160, 175, 11, GOLD if locked else INK)
	if not locked:
		_timer(160, 159)

func _ink_bounds(line: TextLine) -> Rect2:
	# Match visible glyphs rather than the font's padded line box. TextLine
	# draws from the top of that box, with the baseline at line ascent.
	var ts := TextServerManager.get_primary_interface()
	var ink := Rect2()
	var cursor := Vector2(0, line.get_line_ascent())
	for glyph: Dictionary in ts.shaped_text_get_glyphs(line.get_rid()):
		var rid: RID = glyph["font_rid"]
		var px := Vector2i(int(glyph["font_size"]), 0)
		var index: int = glyph["index"]
		var run := Rect2()
		if rid.is_valid() and index > 0:
			ts.font_render_glyph(rid, px, index)
			run = Rect2(ts.font_get_glyph_offset(rid, px, index) + Vector2(glyph["offset"]),
				ts.font_get_glyph_size(rid, px, index))
		for _repeat in int(glyph["repeat"]):
			if run.has_area():
				var bounds := Rect2(run.position + cursor, run.size)
				ink = ink.merge(bounds) if ink.has_area() else bounds
			cursor.x += float(glyph["advance"])
	return ink if ink.has_area() else Rect2(Vector2.ZERO, line.get_size())

func _hit() -> void:
	var last := activity.last
	if last.is_empty():
		return
	draw_rect(FRAME, Color8(4, 8, 18, 175))
	var home := bool(last.get("is_home_run", false))
	var pop := int(activity.plan.get("kind", -1)) == Rules.Swing.POP_FOUL
	var main := "홈런!!" if home else ("빗맞음!!" if pop else
		("파울!!" if last.get("is_foul", false) else "%d 미터!!" % Rules.nearest_even(float(last["meters"]))))
	var px := 72 if home else 24
	var face := logo if home and logo != null else font
	var key := "%d:%s" % [px, main]
	if hit_line_key != key:
		hit_line_key = key
		hit_line.clear()
		hit_line.add_string(main, face, px)
		while hit_line.get_line_width() > FRAME.size.x - 14.0 and px > 8:
			px -= 1
			hit_line.clear()
			hit_line.add_string(main, face, px)
		hit_ink = _ink_bounds(hit_line)
	var center := FRAME.get_center()
	var origin := (center - hit_ink.get_center()).round()
	hit_line.draw(get_canvas_item(), origin + Vector2(2, 2), Color8(80, 40, 0) if home else Color8(20, 24, 40))
	hit_line.draw(get_canvas_item(), origin, Color8(255, 210, 0) if home else TITLE)
	var detail := str(last.get("label", ""))
	if not activity.round_message.is_empty():
		detail += (" · " if not detail.is_empty() else "") + activity.round_message
	_text(detail, center.x, origin.y + hit_ink.end.y + 12, 12, HINT)

func _load_portraits() -> void:
	var ids := [activity.first_char, activity.second_char]
	var key := "%s:%s:%d" % [ids[0], ids[1], activity.winner]
	if key == portrait_key:
		return
	portrait_key = key
	portraits.clear()
	for i in 2:
		var cheer := activity.winner > 0 if i == 0 else activity.winner < 0
		portraits.append(game.data.actor_frames(ids[i], "cheer" if cheer else "idle", i == 0)
			if not ids[i].is_empty() else {})

func _portrait(art: Dictionary, foot: Vector2) -> void:
	var frames: Array = art.get("frames", [])
	if frames.is_empty():
		return
	var frame: Texture2D = frames[int(activity.elapsed * 6.0) % frames.size()]
	var size := frame.get_size() * 4.0
	var scale_ := minf(1.0, minf(118.0 / size.x, 108.0 / size.y))
	size *= scale_
	var pos := foot - Vector2(size.x * 0.5, size.y)
	if art.get("flip", false):
		draw_set_transform(Vector2(pos.x + size.x, pos.y), 0.0, Vector2(-1, 1))
		draw_texture_rect(frame, Rect2(Vector2.ZERO, size), false)
		draw_set_transform(Vector2.ZERO)
	else:
		draw_texture_rect(frame, Rect2(pos, size), false)

func _final() -> void:
	draw_rect(FRAME, Color8(0, 0, 0, 140))
	if activity.mode in [Ball.Mode.NPC, Ball.Mode.DUO_ALT, Ball.Mode.DUO_BATCH]:
		_load_portraits()
		_portrait(portraits[0], Vector2(64, 207))
		_portrait(portraits[1], Vector2(256, 207))
		_text("경기 결과!!", 160, 16, 20, TITLE)
		for i in 2:
			var first := i == 0
			var x := 84.0 if first else 236.0
			var tint := GOLD if (activity.winner == 1 if first else activity.winner == -1) else HINT
			var designator := "1P" if first else ("NPC" if activity.mode == Ball.Mode.NPC else "2P")
			_text("%s %s" % [designator, activity.name_of(activity.first_char if first else activity.second_char)], x, 62, 13, tint, null, 138.0)
			var total := Rules.nearest_even(activity.rules.top_three_meters(activity.carries if first else activity.second_carries))
			var score := "%d점" % (activity.points.x if first else activity.points.y) if activity._alternate() else "홈런 %d" % (activity.homers if first else activity.second_homers)
			_text("%s  /  %dm" % [score, total], x, 81, 11, tint, null, 138.0)
		var y := 106.0
		for i in range(2, activity.match_lines.size()):
			_text(activity.match_lines[i], 160, y, 13, TITLE)
			y += 20.0
	else:
		_text("경기 결과!!", 160, 42, 20, TITLE)
		var y := 72.0
		for row: String in activity.match_lines:
			_text(row, 160, y, 13, INK)
			y += 22.0
	_text("화면을 터치하세요", 160, 220, 11, HINT)

func _ranks() -> void:
	draw_rect(FRAME, Color8(8, 12, 24, 200))
	_text("HIGH SCORE", 160, 18, 14, GOLD)
	var rows: Array = game.save_data.get("baseball_records", [])
	if rows.is_empty():
		_text("(기록 없음)", 160, 52, 11, HINT)
	else:
		_text("순위       기록       이름", 160, 44, 11, HINT)
		for i in mini(8, rows.size()):
			var entry: Dictionary = rows[i]
			var who := str(entry.get("char", ""))
			_text("%d.     %dm     %s" % [i + 1, int(entry.get("score", entry.get("player", 0))),
				activity.name_of(who) if not who.is_empty() else "?"], 160, 62 + i * 16, 11, INK)
	_text("터치해서 메뉴로", 160, 217, 11, HINT)

func _draw() -> void:
	if not is_instance_valid(activity):
		return
	match panel:
		"aim": _aim()
		"power": _power()
		"hit": _hit()
		"final": _final()
		"ranks": _ranks()

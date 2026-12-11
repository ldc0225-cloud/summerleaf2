extends Control
## One tap per clump. Story mode guarantees the clue; replay never gates the story.
signal sound_requested(cue: String)
signal finished(cleared: bool, score: int)

const COLS := 4
const PLOTS := 12
const STORY_CLUE_AT := 5
const REPLAY_BEDS := 2
const GRASS := ["biggrass_1.png", "biggrass_2.png", "biggrass_3.png"]
const LOAM := Color("#9f714c")
const LOAM_LIGHT := Color("#b58357")
const CREAM := Color("#fff6d5")
const INK := Color("#2e4230")

var story := true
var running := false
var done := false
var exiting := false
var clue_found := false
var between_beds := 0.0
var pulled := 0
var treasures := 0
var score := 0
var best := 0
var bed := 0
var remaining := 25.0
var clue := "잎 밑에서 반짝이는 조개껍데기를 찾았어!"
var used: Dictionary = {}
var prizes: Array = []
var fresh := 0.0
var recent := -1
var recent_prize := false
var grass: Array[Texture2D] = []
var plots: Array[Button] = []
var status := Label.new()
var message := Label.new()
var back := Button.new()

func setup(data, step: Dictionary, high_score: int) -> void:
	size = Vector2(320, 240)
	mouse_filter = MOUSE_FILTER_STOP
	texture_filter = TEXTURE_FILTER_NEAREST
	story = str(step.get("mode", "story")).to_lower() != "replay"
	clue = str(step.get("clue_text", clue)).strip_edges()
	if clue.is_empty():
		clue = "반짝이는 보물을 찾았어!"
	best = high_score
	remaining = clampf(float(step.get("seconds", 25.0)), 5.0, 90.0)
	for file: String in GRASS:
		grass.append(data.texture("images/object/" + file))
	var heading := Label.new()
	heading.text = "마당의 작은 보물" if story else "잡초 뽑기"
	heading.position = Vector2(15, 10)
	heading.add_theme_font_size_override("font_size", 16)
	heading.add_theme_color_override("font_color", INK)
	add_child(heading)
	status.position = Vector2(14, 35)
	status.add_theme_color_override("font_color", INK)
	add_child(status)
	message.position = Vector2(12, 205)
	message.size = Vector2(296, 30)
	message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	message.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	message.add_theme_color_override("font_color", INK)
	add_child(message)
	for i in PLOTS:
		var patch := Button.new()
		patch.flat = true
		patch.focus_mode = FOCUS_NONE
		patch.mouse_default_cursor_shape = CURSOR_POINTING_HAND
		patch.tooltip_text = "잡초 뽑기"
		patch.action_mode = BaseButton.ACTION_MODE_BUTTON_PRESS
		patch.position = plot_rect(i).position
		patch.size = plot_rect(i).size
		patch.pressed.connect(pull.bind(i))
		plots.append(patch)
		add_child(patch)
	back.position = Vector2(245, 9)
	back.size = Vector2(62, 25)
	back.text = "나가기"
	back.focus_mode = FOCUS_NONE
	back.pressed.connect(leave)
	add_child(back)
	_set_bed()
	_refresh()

func plot_rect(i: int) -> Rect2:
	return Rect2(13 + (i % COLS) * 74, 59 + floori(float(i) / COLS) * 47, 70, 43)

func _set_bed() -> void:
	used.clear()
	recent = -1
	prizes.clear()
	if not story:
		var bag := range(PLOTS)
		bag.shuffle()
		prizes = bag.slice(0, 3)
	for patch in plots:
		patch.disabled = false

func pull(i: int) -> void:
	if exiting or done or between_beds > 0.0 or i < 0 or i >= PLOTS or used.has(i):
		return
	running = true
	used[i] = true
	plots[i].disabled = true
	pulled += 1
	recent = i
	fresh = 0.62
	recent_prize = (story and pulled == STORY_CLUE_AT) or (not story and i in prizes)
	sound_requested.emit("item_pickup" if recent_prize else "weed_pull")
	if recent_prize:
		treasures += 1
	if story:
		if recent_prize:
			clue_found = true
			_finish()
	else:
		score += 3 if recent_prize else 1
		if used.size() == PLOTS:
			if bed + 1 >= REPLAY_BEDS:
				_finish()
			else:
				between_beds = 0.68
	_refresh()

func tick(dt: float) -> void:
	if exiting:
		return
	if fresh > 0.0:
		fresh = maxf(0.0, fresh - dt)
		queue_redraw()
	if done or story or not running:
		return
	# Don't count the animated handoff as time in which a player can pull.
	if between_beds > 0.0:
		between_beds = maxf(0.0, between_beds - dt)
		if between_beds == 0.0:
			bed += 1
			_set_bed()
		_refresh()
		return
	remaining = maxf(0.0, remaining - dt)
	if remaining == 0.0:
		_finish()
	_refresh()

func _finish() -> void:
	done = true
	running = false
	if not story:
		sound_requested.emit("game_finish")
	for patch in plots:
		patch.disabled = true
	back.text = "돌아가기"

func leave() -> void:
	if exiting:
		return
	exiting = true
	sound_requested.emit("ui_close")
	finished.emit(done and (clue_found if story else true), score)

func _refresh() -> void:
	if story:
		status.text = "%d / %d" % [pulled, STORY_CLUE_AT]
		message.text = clue if clue_found else "잡초를 톡 눌러 뽑아 봐!"
	else:
		status.text = "%d초     %d점     최고 %d점" % [ceili(remaining), score, maxi(score, best)]
		if done:
			message.text = "잡초 %d개 · 보물 %d개 · %d점" % [pulled, treasures, score]
		elif between_beds > 0.0:
			message.text = "다음 화단으로!"
		elif recent_prize and fresh > 0.0:
			message.text = "반짝이는 보물! +3"
		else:
			message.text = "잡초 +1   보물 +3" if running else "첫 잡초를 뽑으면 시작!"
	queue_redraw()

func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), Color("#eee3ba"))
	draw_rect(Rect2(7, 54, 306, 145), Color("#73533d"))
	for i in PLOTS:
		var area := plot_rect(i)
		draw_rect(area, LOAM_LIGHT if i == recent else LOAM)
		var center := area.get_center()
		if not used.has(i):
			var tex := grass[(i + bed) % GRASS.size()] if not grass.is_empty() else null
			if tex:
				var dims: Vector2 = tex.get_size()
				dims *= minf(1.0, 35.0 / dims.y)
				draw_texture_rect(tex, Rect2((center - dims / 2).round(), dims.round()), false)
			else:
				draw_line(center + Vector2(0, 10), center + Vector2(-8, -8), Color("#426d33"), 3)
				draw_line(center + Vector2(0, 10), center + Vector2(6, -9), Color("#568947"), 4)
		else:
			draw_rect(Rect2(center - Vector2(7, 1), Vector2(14, 4)), Color("#79523b"))
	if recent >= 0 and (fresh > 0.0 or (story and clue_found)):
		var at := plot_rect(recent).get_center()
		if recent_prize:
			draw_colored_polygon(PackedVector2Array([at + Vector2(-9, 3), at + Vector2(-6, -6), at + Vector2(0, -9), at + Vector2(6, -6), at + Vector2(9, 3), at + Vector2(0, 7)]), CREAM)
			draw_line(at + Vector2(-4, 2), at + Vector2(-2, -4), Color("#bd8259"), 2)
			draw_line(at + Vector2(4, 2), at + Vector2(2, -4), Color("#bd8259"), 2)
			draw_line(at + Vector2(10, -8), at + Vector2(16, -8), CREAM, 2)
			draw_line(at + Vector2(13, -11), at + Vector2(13, -5), CREAM, 2)
		else:
			var rise := (1.0 - fresh / 0.62) * 12.0
			for mote: Vector2 in [Vector2(-8,-4), Vector2(5,-8), Vector2(10,0)]:
				draw_circle(at + mote - Vector2(0, rise), 2.0, Color(0.96, 0.85, 0.58, fresh / 0.62))

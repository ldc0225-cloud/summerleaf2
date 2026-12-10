extends SceneTree

const Legacy := preload("res://runtime/legacy_data.gd")
const View := preload("res://runtime/race_view.gd")
const Session := preload("res://runtime/race_session.gd")
const CIRCUIT := "bg_circurt01"

var checks := 0
var failures := 0
var view := View.new()
var rows: Array[Dictionary] = []
var canvas := SubViewport.new()

func _initialize() -> void:
	call_deferred("run")

func need(ok: bool, label: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		push_error(label)

func render_items() -> void:
	for i in rows.size():
		view._draw_item(rows[i], Vector4(26 + i * 31, 40, 1.0, 1.0))
	# This is the same summon pad at a scale that formerly hid its star.
	view._draw_item(rows[5], Vector4(26, 59, 0.39, 518.0))

func rendered_mark(im: Image, at: int, top := 19, bottom := 37) -> Vector2i:
	var dark := 0
	var light := 0
	for y in range(top, bottom):
		for x in range(at - 8, at + 9):
			var p := im.get_pixel(x, y)
			if p.a >= 0.65 and p.r < 0.30 and p.g < 0.30 and p.b < 0.33:
				dark += 1
			if p.a >= 0.65 and p.r > 0.91 and p.g > 0.91 and p.b > 0.91:
				light += 1
	return Vector2i(dark, light)

func run() -> void:
	var data := Legacy.new()
	need(data.boot("--source-tree" in OS.get_cmdline_user_args()), "original asset catalog loads")
	var cfg := data.racing_config(CIRCUIT)
	var race := Session.new()
	need(race.configure(CIRCUIT, cfg, ["summer_k", "dani_k"], 1, data.racing_settings, "easy", 100), "original race with real item placements")
	need(race.extras.items.any(func(row): return row["kind"] == "summon" and row["type"] == "speed" and View.item_mark(row) == "☆"), "the real authored summon pad uses its kind, not its hidden speed type")
	view.legacy_data = data
	view.font = data.font()
	for item: Array in [["speed", "normal", "△"], ["slow", "normal", "▽"], ["swap", "normal", "↕"],
			["speed", "secret", "?"], ["speed", "roulette", "↔"], ["speed", "summon", "☆"]]:
		var row := {"type": item[0], "kind": item[1], "asset": "missing-" + str(item[1]) + "-" + str(item[0]), "color": [114, 138, 181]}
		rows.append(row)
		need(View.item_mark(row) == item[2] and view.font.has_char(str(item[2]).unicode_at(0)), "same mark as Pygame exists in bundled font: " + str(item[2]))
		need(view._item_texture(row["asset"]) == null, "absent icon uses fallback")
	var im := Image.create_empty(24, 24, false, Image.FORMAT_RGBA8)
	im.fill(Color("#3f9718"))
	view.item_art["present"] = ImageTexture.create_from_image(im)
	rows.append({"type": "speed", "kind": "normal", "asset": "present", "color": [114, 138, 181]})
	need(view._item_texture("present") == view.item_art["present"], "registered real art takes precedence")
	# This isolated item canvas does not call View.setup(), which owns these nodes.
	view.ground.free()
	view.ground_raster.free()
	view.ground_present.free()
	if DisplayServer.get_name() != "headless":
		canvas.size = Vector2i(245, 64)
		canvas.transparent_bg = true
		canvas.disable_3d = true
		canvas.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		root.add_child(canvas)
		canvas.add_child(view)
		view.draw.connect(render_items)
		await process_frame
		await RenderingServer.frame_post_draw
		var rendered := canvas.get_texture().get_image()
		for i in range(rows.size() - 1):
			var ink := rendered_mark(rendered, 26 + i * 31)
			need(ink.x >= 5 and ink.y >= 3, "draws readable dark outline and bright mark: " + View.item_mark(rows[i]))
			need(rendered.get_pixel(26 + i * 31 - 10, 20).a < 0.01, "outline mark has no rectangular backing")
		var far_ink := rendered_mark(rendered, 26, 46, 63)
		need(far_ink.x >= 5 and far_ink.y >= 3, "distant summon pad keeps a visible star")
		need(rendered.get_pixel(26 + (rows.size() - 1) * 31, 28).is_equal_approx(Color("#3f9718")), "real icon is drawn without a fallback chip or mark")
		var shot := OS.get_environment("JJANG_RACE_ITEM_SCREENSHOT")
		if not shot.is_empty():
			need(rendered.save_png(shot) == OK, "capture all marks")
		canvas.queue_free()
	else:
		view.free()
		canvas.free()
	await process_frame
	print("RACE_ITEM_ART checks=", checks, " failures=", failures)
	quit(0 if failures == 0 else 1)

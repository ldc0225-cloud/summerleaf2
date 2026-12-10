extends Node2D
## Screen-space racing view with one GPU map pass and depth-sorted authored billboards.
const FieldArt := preload("res://runtime/field_art.gd")
const Legacy := preload("res://runtime/legacy_data.gd")
const Extras := preload("res://runtime/race_extras.gd")
const Lens := preload("res://runtime/mode7_camera.gd")
const Drive := preload("res://runtime/race_drive.gd")
const PathRules := preload("res://runtime/race_path.gd")
const Road := preload("res://runtime/race_road.gd")
const SIZE := Vector2i(320, 240)
var camera := Lens.new()
var ground := ColorRect.new()
var ground_raster := SubViewport.new()
var ground_present := TextureRect.new()
var minimap_enabled := true
var ground_material: ShaderMaterial
var art: Dictionary = {}
var item_art: Dictionary = {}
var legacy_data
var extras: Extras
var rain_phase := 0.0
var course_art: Array[Dictionary] = []
var art_clock := 0.0
var map: Texture2D
var riders: Array[Drive] = []
var labels: Array[String] = []
var bodies: Array[Dictionary] = []
var font: Font
var lead_heading := 0.0
var config: Dictionary
var strength := 1.0
var minimap := Rect2()
var minimap_scale := 0.0625
var minimap_texture: Texture2D

func setup(legacy, cfg: Dictionary, path: PathRules, raw_map: Texture2D, racers: Array[Drive], ids: Array[String], effects: Extras = null, scene: Dictionary = {}) -> bool:
	if racers.is_empty() or raw_map == null:
		return false
	config = cfg
	riders = racers
	extras = effects
	legacy_data = legacy
	map = Road.bake(raw_map, path, cfg)
	minimap_texture = map
	ground_raster.disable_3d = true
	ground_raster.size = SIZE
	ground_raster.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(ground_raster)
	ground.size = Vector2(SIZE)
	ground.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ground_raster.add_child(ground)
	ground_present.texture = ground_raster.get_texture()
	ground_present.position = Vector2.ZERO
	ground_present.size = Vector2(SIZE)
	ground_present.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	ground_present.stretch_mode = TextureRect.STRETCH_SCALE
	ground_present.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	ground_present.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ground_present.show_behind_parent = true
	add_child(ground_present)
	font = legacy.font()
	for row in scene.get("objects", []):
		if row is Dictionary:
			_load_course_art(row)
	for key in ["front", "left"]:
		art[key] = legacy.frames_in("images/character/racing/moveinchworm_racing_" + key)
	for id in ids:
		var data: Dictionary = legacy.characters.get(id, {})
		labels.append(str(data.get("display_name", data.get("name", id))))
		bodies.append(legacy.actor_frames(id, "seat_idle", true))
	var dim := map.get_size()
	minimap_scale = clampf(float(cfg.get("minimap_scale", 0.0625)), 0.01, 0.25)
	var minimap_size := Vector2(dim) * minimap_scale
	minimap = Rect2(Vector2(SIZE.x - minimap_size.x - SIZE.x * float(cfg.get("minimap_margin_x_frac", 0.015)),
		float(SIZE.y) * float(cfg.get("minimap_top_frac", 0.075))), minimap_size)
	lead_heading = riders[0].heading
	strength = clampf(float(cfg.get("rotate3d_strength", 1.0)), 0.01, 1.0)
	_camera_update(0.0, false)
	return true

func _camera_update(dt: float, ceremony: bool) -> void:
	var lead := riders[0]
	var desired := lead.heading + (PI if ceremony else 0.0)
	var rate := float(config.get("ceremony_cam_turn_rad", 1.35)) if ceremony else float(config.get("cam_turn_rate_rad", 3.4))
	lead_heading = rotate_toward(lead_heading, desired, dt * maxf(0.01, rate))
	var behind := 200.0 * strength
	camera.setup(SIZE, lead.world - Vector2.from_angle(lead_heading) * behind, lead_heading, {"player_screen_x_frac": 0.5}, strength, behind)
	if ground_material == null:
		ground_material = camera.material_for(map)
		ground.material = ground_material
	else:
		camera.update_material(ground_material)
	queue_redraw()

func display_options(scale: float, show_map: bool) -> void:
	var factor := clampf(scale, 0.25, 1.0)
	var pixels := Vector2i(Vector2(SIZE) * factor)
	ground_raster.size = pixels
	ground.size = Vector2(pixels)
	minimap_enabled = show_map
	queue_redraw()

func show_tick(dt: float, ceremony := false) -> void:
	if not riders.is_empty():
		rain_phase = fposmod(rain_phase + dt * 260.0, 240.0)
		art_clock += maxf(0.0, dt)
		_camera_update(dt, ceremony)

func _frames(racer: Drive) -> Array:
	var key := "left" if absf(racer.lane - racer.lane_target) > 0.12 else "front"
	var series: Array = art.get(key, [])
	return art.get("front", []) if series.is_empty() else series

func _draw_sprite(tex: Texture2D, feet: Vector2, scale: float, flip: bool, tint := Color.WHITE) -> void:
	var dim := tex.get_size() * scale
	var at := (feet - Vector2(dim.x * 0.5, dim.y)).round()
	if flip:
		draw_set_transform(at + Vector2(dim.x, 0), 0.0, Vector2(-1, 1))
		draw_texture_rect(tex, Rect2(Vector2.ZERO, dim), false, tint)
		draw_set_transform(Vector2.ZERO)
	else:
		draw_texture_rect(tex, Rect2(at, dim), false, tint)

func _draw_racer(i: int, pixel: Vector4) -> void:
	if pixel.z <= 0.0:
		return
	var at := Vector2(pixel.x, pixel.y)
	if not Rect2(Vector2(-96, -96), Vector2(SIZE) + Vector2(192, 192)).has_point(at):
		return
	var rider := riders[i]
	var worm := _frames(rider)
	var frame := 0 if worm.is_empty() else rider.frame % worm.size()
	var sc := pixel.z
	if not worm.is_empty():
		_draw_sprite(worm[frame], at, sc, rider.lane_target > rider.lane + 0.12)
	if i < bodies.size():
		var frames: Array = bodies[i].get("frames", [])
		var lift: Array = config.get("inchworm_seat_lift_px", [8, 12, 16, 20, 24, 20, 16, 12])
		var offset := float(lift[frame % lift.size()]) * sc if not lift.is_empty() else 12.0 * sc
		if not frames.is_empty():
			_draw_sprite(frames[0], at - Vector2(0, offset), sc, bodies[i].get("flip", false))
	if i < labels.size() and font != null:
		var display := labels[i]
		var width := font.get_string_size(display, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
		var top := Vector2(at.x - width * 0.5, at.y - float(config.get("namebox_head_off_px", 42.0)))
		draw_string_outline(font, top, display, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, 3, Color("#20233a"))
		draw_string(font, top, display, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color.WHITE)

# Same temporary marks as the original Pygame race. The special pad kind
# wins over the effect (a summon point can be authored with "type": "speed").
const ITEM_MARKS := {"speed": "△", "slow": "▽", "swap": "↕", "secret": "?",
	"roulette": "↔", "summon": "☆"}

static func item_mark(row: Dictionary) -> String:
	var kind := str(row.get("kind", "normal")).to_lower()
	var type := str(row.get("type", "speed")).to_lower()
	return ITEM_MARKS.get(kind, ITEM_MARKS.get(type, "?"))

func _item_texture(key: String) -> Texture2D:
	if key.is_empty():
		return null
	if not item_art.has(key):
		var object: Dictionary = legacy_data.objects.get(key, {})
		var frames: Array = legacy_data.object_frames(object) if not object.is_empty() else []
		if frames.is_empty():
			var relative := "images/object/" + key + ".png"
			var file: String = legacy_data.asset(relative)
			if ResourceLoader.exists(file, "Texture2D") or FileAccess.file_exists(file):
				item_art[key] = legacy_data.texture(relative)
			else:
				frames = legacy_data.frames_in("images/object/" + key)
				item_art[key] = frames[0] if not frames.is_empty() else null
		else:
			item_art[key] = frames[0]
	return item_art[key]

func _draw_item(row: Dictionary, pixel: Vector4) -> void:
	var point := Vector2(pixel.x, pixel.y)
	if pixel.z <= 0.0 or not Rect2(-32, -32, 384, 304).has_point(point):
		return
	var texture := _item_texture(str(row.get("asset", "")).strip_edges())
	if texture != null:
		_draw_sprite(texture, point, pixel.z, false)
		return
	if font == null:
		return
	# Keep the original depth cue, but don't let the mark disappear into
	# a tiny square at the horizon. The course remains visible behind it.
	var side := clampi(roundi(24.0 * pixel.z), 6, 32)
	var mark := item_mark(row)
	var size_px := clampi(roundi(side * 0.60), 11, 19)
	var width := font.get_string_size(mark, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px).x
	var y := (font.get_ascent(size_px) - font.get_descent(size_px)) * 0.5
	var origin := (point + Vector2(-width * 0.5, y - side * 0.5)).round()
	draw_string_outline(font, origin, mark, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, 5, Color("#202336"))
	draw_string_outline(font, origin, mark, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, 1, Color.WHITE)
	draw_string(font, origin, mark, HORIZONTAL_ALIGNMENT_LEFT, -1, size_px, Color.WHITE)

func _draw_trail(rider: Drive) -> void:
	var color := Color.TRANSPARENT
	var length := 0.0
	if rider.slip_mul > 1.01:
		color = Color(0.43, 1.0, 0.6, 0.75)
		length = float(config.get("afterburner_len_slip", 72.0))
	elif rider.trail_time > 0.0:
		color = Color(1.0, 0.32, 0.19, 0.80)
		length = float(config.get("afterburner_len_speed", 36.0))
	elif rider.yellow_trail:
		color = Color(1.0, 0.85, 0.25, 0.70)
		length = float(config.get("afterburner_len_slip", 72.0))
	if length <= 0.0:
		return
	var previous := camera.project(rider.world, 3.0)
	for i in range(1, 7):
		var part := float(i) / 6.0
		var at := rider.path.lane_point(rider.s - part * length, rider.lane, float(config.get("lane_width", 30.0)))
		var projected := camera.project(at, 3.0)
		if previous.z > 0.0 and projected.z > 0.0:
			var shade := color
			shade.a *= (1.0 - part * 0.83)
			draw_line(Vector2(previous.x, previous.y), Vector2(projected.x, projected.y), shade, maxf(1.0, projected.z * 9.0 * (1.0 - part)))
		previous = projected

func _draw_push_warning() -> void:
	if extras == null or extras.ai_push_rider == null or font == null:
		return
	var pixel := camera.project(extras.ai_push_rider.world, 48.0)
	if pixel.z <= 0.0 or not Rect2(8, 38, 304, 190).has_point(Vector2(pixel.x, pixel.y)):
		return
	var mark := "▶" if extras.ai_push_dir > 0 else "◀"
	var pos := Vector2(pixel.x - 7.0, pixel.y).round()
	draw_string_outline(font, pos, mark, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, 4, Color("#303142"))
	draw_string(font, pos, mark, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color("#ffd573"))

func _draw_weather() -> void:
	if extras == null:
		return
	for effect in extras.flashes:
		var pixel := camera.project(effect["at"], 4.0)
		if pixel.z > 0.0:
			var fraction := clampf(float(effect["time"]) / maxf(0.05, float(effect["duration"])), 0.0, 1.0)
			var paint: Color = effect["color"]
			paint.a *= fraction
			draw_arc(Vector2(pixel.x, pixel.y), maxf(2.0, pixel.z * (6.0 + (1.0 - fraction) * 19.0)), 0.0, TAU, 16, paint, 2.0)
	if extras.active_weather == "rain":
		for i in 36:
			var at := Vector2(fposmod(i * 97.0 + rain_phase * 0.2, 320.0), fposmod(i * 67.0 + rain_phase, 240.0))
			draw_line(at, at + Vector2(-2, 8), Color(0.69, 0.84, 1.0, 0.43), 1.0)

func _load_course_art(row: Dictionary) -> void:
	var object_id := str(row.get("name", ""))
	if object_id.is_empty():
		return
	var spec: Dictionary = legacy_data.objects.get(object_id, {}).duplicate()
	spec.merge(row, true)
	if not FieldArt.on(spec.get("visible", spec.get("is_visible", true))):
		return
	var frames: Array[Texture2D] = legacy_data.object_frames(spec)
	if frames.is_empty():
		return
	course_art.append({
		"frames": frames, "at": Legacy.vec(spec.get("pos")), "height": FieldArt.number(spec.get("height"), 0.0),
		"wall": FieldArt.is_wall(spec), "axis": FieldArt.wall_axis(FieldArt.wall_angle(spec)),
		"scale": clampf(FieldArt.number(spec.get("zoom"), 1.0), 0.5, 2.0),
		"tint": Color(1.0, 1.0, 1.0, clampf(FieldArt.number(spec.get("alpha"), 255.0) / 255.0, 0.0, 1.0)),
		"layer": int(FieldArt.number(spec.get("layer"), 0.0)),
		"period": maxf(0.016, FieldArt.number(spec.get("anim_delay"), 120.0) / 1000.0),
	})

func _queue_prop(prop: Dictionary, order: Array[Dictionary]) -> void:
	var frames: Array = prop["frames"]
	var tex: Texture2D = frames[int(art_clock / float(prop["period"])) % frames.size()]
	var center: Vector2 = prop["at"]
	var height := float(prop["height"])
	var scale := float(prop["scale"])
	var pixel := camera.project(center, height)
	if not prop["wall"]:
		if pixel.z <= 0.0:
			return
		var dim := tex.get_size() * scale * pixel.z
		var box := Rect2(Vector2(pixel.x - dim.x * 0.5, pixel.y - dim.y), dim)
		if box.intersects(Rect2(Vector2.ZERO, Vector2(SIZE))):
			order.append({"prop": prop, "pixel": pixel, "texture": tex, "layer": prop["layer"]})
		return
	var line: Vector2 = prop["axis"] * tex.get_width()
	var edge := center - line * 0.5
	var span := FieldArt.wall_span(camera.origin, camera.forward, edge, line, maxf(1.0, camera.near * 0.25) + 0.001)
	if span.y <= span.x:
		return
	var a := camera.project(edge + line * span.x, height)
	var b := camera.project(edge + line * span.y, height)
	var bitmap_height := tex.get_height() * scale
	var top := minf(a.y - bitmap_height * a.z, b.y - bitmap_height * b.z)
	var bottom := maxf(a.y, b.y)
	var bounds := Rect2(minf(a.x, b.x) - 1.0, top, maxf(2.0, absf(b.x - a.x) + 2.0), bottom - top)
	if bounds.intersects(Rect2(Vector2.ZERO, Vector2(SIZE))):
		order.append({"prop": prop, "pixel": Vector4(0, 0, 1, maxf(pixel.w, minf(a.w, b.w))),
			"texture": tex, "layer": prop["layer"], "edge": edge, "line": line, "span": span, "ends": Vector2(a.w, b.w)})

func _draw_prop(row: Dictionary) -> void:
	var prop: Dictionary = row["prop"]
	var tex: Texture2D = row["texture"]
	var tint: Color = prop["tint"]
	var scale: float = prop["scale"]
	var depth: Vector4 = row["pixel"]
	if not prop["wall"]:
		_draw_sprite(tex, Vector2(depth.x, depth.y), depth.z * scale, false, tint)
		return
	var ends: Vector2 = row["ends"]
	var ratio := maxf(ends.x, ends.y) / maxf(0.001, minf(ends.x, ends.y))
	# A projected wall's width and height change with depth. A few GPU quads
	# suffice instead of the original one CPU blit per image column.
	var strips := clampi(ceili(ratio * 2.0), 2, 16) if ratio > 1.04 else 1
	var along: Vector2 = row["line"]
	var edge: Vector2 = row["edge"]
	var span: Vector2 = row["span"]
	var height: float = prop["height"]
	var tall := float(tex.get_height()) * scale
	var a := camera.project(edge + along * span.x, height)
	var shades := PackedColorArray([tint])
	for index in strips:
		var ua := lerpf(span.x, span.y, float(index) / strips)
		var ub := lerpf(span.x, span.y, float(index + 1) / strips)
		var b := camera.project(edge + along * ub, height)
		var x1 := b.x if absf(b.x - a.x) >= 1.0 else a.x + (1.0 if b.x >= a.x else -1.0)
		var vertices := PackedVector2Array([Vector2(a.x, a.y - tall * a.z), Vector2(x1, b.y - tall * b.z), Vector2(x1, b.y), Vector2(a.x, a.y)])
		var uv := PackedVector2Array([Vector2(ua, 0), Vector2(ub, 0), Vector2(ub, 1), Vector2(ua, 1)])
		draw_polygon(vertices, shades, uv, tex)
		a = b

func _draw() -> void:
	if map == null:
		return
	var order: Array[Dictionary] = []
	for prop in course_art:
		_queue_prop(prop, order)
	for i in riders.size():
		_draw_trail(riders[i])
		order.append({"index": i, "pixel": camera.project(riders[i].world)})
	if extras != null:
		for item in extras.items:
			if not item["taken"]:
				order.append({"item": item, "pixel": camera.project(extras.position_of(item), float(config.get("item_draw_height", 10.0)))})
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var al := int(a.get("layer", 0))
		var bl := int(b.get("layer", 0))
		return al < bl if al != bl else a["pixel"].w > b["pixel"].w)
	for row in order:
		if row.has("prop"):
			_draw_prop(row)
		elif row.has("item"):
			_draw_item(row["item"], row["pixel"])
		else:
			_draw_racer(row["index"], row["pixel"])
	_draw_weather()
	_draw_push_warning()
	if minimap_enabled and bool(config.get("minimap_enabled", true)):
		var alpha := clampf(float(config.get("minimap_alpha", 215)) / 255.0, 0.0, 1.0)
		draw_texture_rect(minimap_texture, minimap, false, Color(1, 1, 1, alpha))
		for i in riders.size():
			draw_circle(minimap.position + riders[i].world * minimap_scale, 2.0, Color.GOLD if i == 0 else Color.WHITE)

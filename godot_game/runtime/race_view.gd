extends Node2D
## Screen-space racing view with one GPU map pass and depth-sorted authored billboards.
const Lens := preload("res://runtime/mode7_camera.gd")
const Drive := preload("res://runtime/race_drive.gd")
const PathRules := preload("res://runtime/race_path.gd")
const Road := preload("res://runtime/race_road.gd")
const SIZE := Vector2i(320, 240)
var camera := Lens.new()
var ground := ColorRect.new()
var ground_material: ShaderMaterial
var art: Dictionary = {}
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

func setup(legacy, cfg: Dictionary, path: PathRules, raw_map: Texture2D, racers: Array[Drive], ids: Array[String]) -> bool:
	if racers.is_empty() or raw_map == null:
		return false
	config = cfg
	riders = racers
	map = Road.bake(raw_map, path, cfg)
	minimap_texture = map
	ground.size = Vector2(SIZE)
	ground.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ground.show_behind_parent = true
	add_child(ground)
	font = legacy.font()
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

func show_tick(dt: float, ceremony := false) -> void:
	if not riders.is_empty():
		_camera_update(dt, ceremony)

func _frames(racer: Drive) -> Array:
	var key := "left" if absf(racer.lane - racer.lane_target) > 0.12 else "front"
	var series: Array = art.get(key, [])
	return art.get("front", []) if series.is_empty() else series

func _draw_sprite(tex: Texture2D, feet: Vector2, scale: float, flip: bool) -> void:
	var dim := tex.get_size() * scale
	var at := (feet - Vector2(dim.x * 0.5, dim.y)).round()
	if flip:
		draw_set_transform(at + Vector2(dim.x, 0), 0.0, Vector2(-1, 1))
		draw_texture_rect(tex, Rect2(Vector2.ZERO, dim), false)
		draw_set_transform(Vector2.ZERO)
	else:
		draw_texture_rect(tex, Rect2(at, dim), false)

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

func _draw() -> void:
	if map == null:
		return
	var order: Array[Dictionary] = []
	for i in riders.size():
		order.append({"index": i, "pixel": camera.project(riders[i].world)})
	order.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a["pixel"].w > b["pixel"].w)
	for row in order:
		_draw_racer(row["index"], row["pixel"])
	if bool(config.get("minimap_enabled", true)):
		var alpha := clampf(float(config.get("minimap_alpha", 215)) / 255.0, 0.0, 1.0)
		draw_texture_rect(minimap_texture, minimap, false, Color(1, 1, 1, alpha))
		for i in riders.size():
			draw_circle(minimap.position + riders[i].world * minimap_scale, 2.0, Color.GOLD if i == 0 else Color.WHITE)

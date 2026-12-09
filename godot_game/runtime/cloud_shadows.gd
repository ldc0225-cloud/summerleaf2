extends Node2D
## World-space silhouettes. The original cloud PNGs supply only opacity, never RGB.

const BASE_CELL := 320.0
const DIRECTIONS := [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]

var rng := RandomNumberGenerator.new()
var enabled := false
var wind := Vector2.ZERO
var shade := Color(0, 0, 0, 30.0 / 255.0)
var shadows: Array[Dictionary] = []
var source_textures: Array[Texture2D] = []
var textures: Array[Texture2D] = []
var texture_sizes: Array[Vector2] = []
var soften_cache: Dictionary = {}
var direction_setting := ""
var view_world := Rect2()
var speed := 15.0
var frequency := 0.5
var cell_size := BASE_CELL
var jitter := 0.42
var capacity := 200
var scale_min := 0.8
var scale_max := 1.4
var spawn_credit := 0.0
var seed_needed := false

func setup(legacy) -> void:
	rng.randomize()
	# Linear filtering only affects these softened shadow silhouettes.
	texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR
	for i in range(1, 4):
		var tex: Texture2D = legacy.texture("images/fx/cloud%d.png" % i)
		if tex != null:
			source_textures.append(tex)
			texture_sizes.append(tex.get_size())
	clear()

func configure(step: Dictionary) -> void:
	var raw: Variant = step.get("on", true)
	var turn_on := (str(raw).strip_edges().to_lower() in ["1", "true", "t", "yes", "y", "on"]) if raw is String else bool(raw)
	if not turn_on:
		clear()
		return
	var wanted := str(step.get("dir", step.get("direction", "RANDOM"))).strip_edges().to_upper()
	if wanted not in ["SE", "SW", "NE", "NW"]:
		wanted = "RANDOM"
	if not enabled or wanted != direction_setting:
		shadows.clear()
		spawn_credit = 0.0
		seed_needed = true
		direction_setting = wanted
		wind = _direction(wanted)
	speed = clampf(_number(step.get("speed"), 15.0), 0.0, 1000.0)
	frequency = clampf(_number(step.get("freq", step.get("frequency")), 0.5), 0.0, 12.0)
	cell_size = clampf(_number(step.get("grid_cell"), BASE_CELL), 24.0, 800.0)
	jitter = clampf(_number(step.get("grid_jitter"), 0.42), 0.0, 0.49)
	capacity = clampi(int(_number(step.get("grid_max"), 200.0)), 8, 400)
	shade.a = clampf(_number(step.get("alpha"), 30.0), 0, 255) / 255.0
	var a := clampf(_number(step.get("scale_min"), 0.8), 0.2, 4.0)
	var b := clampf(_number(step.get("scale_max"), 1.4), 0.2, 4.0)
	scale_min = minf(a, b)
	scale_max = maxf(a, b)
	_set_softness(clampf(_number(step.get("soften"), 0.8), 0.0, 1.0))
	enabled = true
	show()
	queue_redraw()

func clear() -> void:
	enabled = false
	shadows.clear()
	spawn_credit = 0.0
	seed_needed = false
	direction_setting = ""
	wind = Vector2.ZERO
	hide()
	queue_redraw()

func tick(dt: float, visible_world: Rect2, map_size: Vector2) -> void:
	if not enabled or textures.is_empty() or not visible_world.has_area():
		return
	view_world = visible_world
	var extent := 0.0
	for px in texture_sizes:
		extent = maxf(extent, maxf(px.x, px.y) * scale_max)
	var margin := maxf(96.0, extent + cell_size * 0.35)
	var extended := Rect2(Vector2.ZERO, map_size).grow(margin + extent * 1.2 + cell_size)
	if seed_needed:
		_seed(view_world, margin)
		seed_needed = false
	var elapsed := clampf(dt, 0.0, 0.25)
	var movement := wind * speed * elapsed
	for k in range(shadows.size() - 1, -1, -1):
		shadows[k]["at"] += movement
		if not extended.has_point(shadows[k]["at"]):
			shadows.remove_at(k)
	if speed > 0.0:
		spawn_credit += elapsed * frequency
		while spawn_credit >= 1.0:
			spawn_credit -= 1.0
			if shadows.size() < capacity:
				_spawn_stream(view_world, margin + extent * 0.2)
	queue_redraw()

func _seed(view: Rect2, margin: float) -> void:
	var halo := view.grow(margin * 0.35)
	var first := Vector2i((halo.position / cell_size - Vector2(0.5, 0.5)).floor())
	var last := Vector2i((halo.end / cell_size - Vector2(0.5, 0.5)).ceil())
	var bins: Array[Vector2i] = []
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			bins.append(Vector2i(x, y))
	var count := mini(bins.size(), mini(capacity, maxi(12, int(bins.size() * 0.55))))
	for i in count:
		var index := rng.randi_range(i, bins.size() - 1)
		var cell := bins[index]
		bins[index] = bins[i]
		bins[i] = cell
		var offset := Vector2(rng.randf_range(-jitter, jitter), rng.randf_range(-jitter, jitter))
		var at := (Vector2(cell) + Vector2(0.5, 0.5) + offset) * cell_size
		_append(at + wind * cell_size * rng.randf_range(0.15, 1.8) if speed > 0.0 else at)

func _spawn_stream(view: Rect2, pad: float) -> void:
	var at := Vector2.ZERO
	var extra := rng.randf_range(0.0, cell_size * 0.5)
	if rng.randi_range(0, 1) == 0:
		at = Vector2(view.position.x - pad - extra if wind.x > 0.0 else view.end.x + pad + extra,
			rng.randf_range(view.position.y - pad * 0.2, view.end.y + pad * 0.2))
	else:
		at = Vector2(rng.randf_range(view.position.x - pad * 0.2, view.end.x + pad * 0.2),
			view.position.y - pad - extra if wind.y > 0.0 else view.end.y + pad + extra)
	_append(at)

func _append(at: Vector2) -> void:
	shadows.append({"at": at, "scale": rng.randf_range(scale_min, scale_max), "tex": rng.randi_range(0, textures.size() - 1)})

func _direction(preset: String) -> Vector2:
	var slot := ["SE", "SW", "NE", "NW"].find(preset)
	return DIRECTIONS[slot if slot >= 0 else rng.randi_range(0, DIRECTIONS.size() - 1)].normalized()

func _set_softness(soften: float) -> void:
	var key := roundi(soften * 100.0)
	if soften_cache.has(key):
		textures.assign(soften_cache[key])
		return
	var prepared: Array[Texture2D] = []
	for source in source_textures:
		var replacement: Texture2D = source
		if soften > 0.0:
			var pixels := source.get_image()
			if pixels != null and not pixels.is_empty():
				pixels = pixels.duplicate()
				if not pixels.is_compressed() or pixels.decompress() == OK:
					var ratio := 1.0 - 0.65 * soften
					pixels.resize(maxi(8, roundi(pixels.get_width() * ratio)), maxi(8, roundi(pixels.get_height() * ratio)), Image.INTERPOLATE_BILINEAR)
					replacement = ImageTexture.create_from_image(pixels)
		prepared.append(replacement)
	if soften_cache.size() >= 3:
		soften_cache.erase(soften_cache.keys()[0])
	soften_cache[key] = prepared
	textures.assign(prepared)

func _draw() -> void:
	if not enabled:
		return
	for shadow in shadows:
		var index: int = shadow["tex"]
		var px := texture_sizes[index] * float(shadow["scale"])
		var at: Vector2 = shadow["at"]
		var area := Rect2(at - px * 0.5, px)
		if area.intersects(view_world):
			draw_texture_rect(textures[index], area, false, shade)

static func _number(value: Variant, fallback: float) -> float:
	if value is float or value is int:
		return float(value)
	if value is String and value.strip_edges().is_valid_float():
		return float(value)
	return fallback

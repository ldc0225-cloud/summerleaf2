extends RefCounted
## Paint the authored road once at map resolution, never inside the Mode 7 frame loop.
const Track := preload("res://runtime/race_path.gd")
const LANES := [Color8(210, 60, 60), Color8(235, 205, 70), Color8(70, 115, 230)]

static func bake(backdrop: Texture2D, path: Track, cfg: Dictionary) -> Texture2D:
	if backdrop == null or not bool(cfg.get("road_draw_enabled", true)) or path.length <= 0.0:
		return backdrop
	var pixels := backdrop.get_image()
	if pixels == null or pixels.is_empty():
		return backdrop
	pixels = pixels.duplicate()
	if pixels.is_compressed() and pixels.decompress() != OK:
		return backdrop
	pixels.convert(Image.FORMAT_RGBA8)
	var width := maxf(6.0, float(cfg.get("lane_width", 30.0)))
	var border := maxf(0.0, float(cfg.get("road_border_px", 3.0)))
	var n := maxi(2, ceili(path.length / maxf(2.0, width * 0.25)))
	var samples := PackedVector4Array()
	for i in n + 1:
		var s := path.sample(path.length * float(i) / n)
		samples.append(Vector4(s.x, s.y, -sin(s.z), cos(s.z)))
	if border > 0.0:
		var ink := _color(cfg.get("road_border_color"), Color8(40, 40, 46))
		var r := ceili(width * 1.5 + border)
		for sample in samples:
			_disc(pixels, Vector2i(roundi(sample.x), roundi(sample.y)), r, ink)
	var authored: Variant = cfg.get("road_lane_colors", [])
	var radius := ceili(width * 0.5)
	for lane in LANES.size():
		var ink: Color = _color(authored[lane], LANES[lane]) if authored is Array and authored.size() > lane else LANES[lane]
		var offset := width * (lane - 1)
		for sample in samples:
			var center := Vector2i(roundi(sample.x + sample.z * offset), roundi(sample.y + sample.w * offset))
			_disc(pixels, center, radius, ink)
	return ImageTexture.create_from_image(pixels)

static func _color(value: Variant, fallback: Color) -> Color:
	if value is Array and value.size() >= 3:
		return Color8(clampi(int(value[0]), 0, 255), clampi(int(value[1]), 0, 255), clampi(int(value[2]), 0, 255))
	return fallback

static func _disc(pixels: Image, center: Vector2i, radius: int, ink: Color) -> void:
	var left := maxi(0, center.x - radius)
	var right := mini(pixels.get_width() - 1, center.x + radius)
	if left > right:
		return
	var top := maxi(0, center.y - radius)
	var bottom := mini(pixels.get_height() - 1, center.y + radius)
	for y in range(top, bottom + 1):
		var dy := y - center.y
		var span := floori(sqrt(float(radius * radius - dy * dy)))
		var x0 := maxi(left, center.x - span)
		var x1 := mini(right, center.x + span)
		if x0 <= x1:
			pixels.fill_rect(Rect2i(x0, y, x1 - x0 + 1, 1), ink)

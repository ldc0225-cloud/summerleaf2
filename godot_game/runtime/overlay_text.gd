extends Node2D
## Measure the authored text surface, not a fixed Label box. Each authored line
## starts at its left edge; the anchor is applied to the whole surface.
const RING := [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN,
	Vector2(-1, -1), Vector2(1, -1), Vector2(-1, 1), Vector2(1, 1)]
const FONT_PATHS := {
	"logo": "fonts/Pinkfong Baby Shark Font_ Bold.ttf",
	"default": "fonts/mulmaru(16).ttf",
}
const DEFAULT_UI := {"font_key": "default", "size_320": 12, "color": [0, 0, 0],
	"outline_px_320": 1, "outline_color": [255, 255, 255]}
const DEFAULT_LOGO := {"font_key": "logo", "size_320": 36, "color": [255, 255, 0],
	"outline_px_320": 2, "outline_color": [40, 20, 0]}

var font: Font
var font_size: int
var fill: Color
var outline: Color
var edge: int
var soft: int
var lines: PackedStringArray
var extent: Vector2
var pad: int
var advance: float

static func rgb(value: Variant, fallback: Color) -> Color:
	var parts: Variant = str(value).split(",") if value is String else value
	if not (parts is Array or parts is PackedStringArray) or parts.size() < 3:
		return fallback
	for i in 3:
		if not str(parts[i]).strip_edges().is_valid_float():
			return fallback
	return Color8(clampi(int(float(parts[0])), 0, 255), clampi(int(float(parts[1])), 0, 255),
		clampi(int(float(parts[2])), 0, 255))

func setup(text: String, step: Dictionary, data, font_cache: Dictionary, screen: Vector2) -> void:
	var requested := str(step.get("font", "")).strip_edges().to_lower()
	var is_logo := requested in ["logo", "title"]
	var profile: Dictionary = (DEFAULT_LOGO if is_logo else DEFAULT_UI).duplicate()
	var cfg: Dictionary = data.overlay_profiles
	var profiles: Variant = cfg.get("profiles", {})
	if profiles is Dictionary:
		var saved: Variant = profiles.get("logo" if is_logo else "ui", {})
		if saved is Dictionary:
			profile.merge(saved, true)
	var key := requested if not requested.is_empty() else str(profile["font_key"])
	# 'dialog' is an explicit typeface key but still uses the original UI slot.
	var path: String = FONT_PATHS.get(key, FONT_PATHS["default"])
	var antialias := bool(profile.get("antialias", false))
	var cache_key := [path, antialias]
	if not font_cache.has(cache_key):
		var base: Font = data.font(path)
		if base is FontFile:
			base = base.duplicate()
			base.antialiasing = TextServer.FONT_ANTIALIASING_GRAY if antialias else TextServer.FONT_ANTIALIASING_NONE
		font_cache[cache_key] = base
	font = font_cache[cache_key]
	var layout: Variant = cfg.get("layout", {})
	var ref := float(layout.get("UI_TEXT_REFERENCE_WIDTH", 320.0)) if layout is Dictionary else 320.0
	var profile_scale := screen.x / (ref if ref > 0.0 else 320.0)
	var step_scale := 1.0 if step.get("ui_scale", true) == false else profile_scale
	var authored_size: Variant = step.get("size")
	if authored_size == null:
		authored_size = step.get("font_size")
	if authored_size == null:
		authored_size = profile["size_320"]
	font_size = clampi(roundi(float(authored_size) * step_scale), 6, 256)
	fill = rgb(step.get("color"), Color.BLACK)
	if bool(profile.get("force_color", true)):
		fill = rgb(profile["color"], fill)
	outline = rgb(profile["outline_color"], Color.WHITE)
	var glyph_height := ceilf(font.get_height(font_size))
	edge = clampi(roundi(float(profile["outline_px_320"]) * profile_scale), 0, 6) if bool(profile.get("outline_enabled", true)) else 0
	if glyph_height <= 8:
		edge = 0
	elif glyph_height <= 26:
		edge = mini(edge, 1)
	soft = clampi(roundi(clampf(float(profile.get("soft_px_320", 0)), 0.0, 8.0) * profile_scale), 0, 24)
	pad = edge + soft + 3 if edge > 0 or soft > 0 else 0
	lines = text.replace("\r\n", "\n").split("\n")
	var height := glyph_height + 2.0 * pad
	advance = height + roundf(float(step.get("line_gap", 2)) * step_scale)
	extent = Vector2(4.0, maxf(1.0, height + (lines.size() - 1) * advance))
	for line in lines:
		extent.x = maxf(extent.x, ceilf(font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x) + 2.0 * pad)
	var margin := (Vector2(float(step.get("margin_x", 0)), float(step.get("margin_y", 0))) * step_scale).round()
	position = anchor(str(step.get("anchor", "center")), extent, margin, screen)
	z_index = 11

static func anchor(value: String, box: Vector2, margin: Vector2, screen: Vector2) -> Vector2:
	var middle := ((screen - box) * 0.5).floor() + margin
	var right := screen.x - box.x - margin.x
	var bottom := screen.y - box.y - margin.y
	match value.strip_edges().to_lower():
		"tl", "top_left", "left_top": return margin
		"tr", "top_right", "right_top", "right": return Vector2(right, margin.y)
		"bl", "bottom_left", "left_bottom": return Vector2(margin.x, bottom)
		"br", "bottom_right", "right_bottom": return Vector2(right, bottom)
		"left", "l", "west": return Vector2(margin.x, middle.y)
		"top", "upper", "north": return Vector2(middle.x, margin.y)
		"bottom", "lower", "south": return Vector2(middle.x, bottom)
	return middle

func scroll_offset(value: String, screen: Vector2) -> Vector2:
	var offset := screen + extent + Vector2(8, 8)
	match value.strip_edges().to_lower():
		"right", "r", "east": return Vector2(offset.x, 0)
		"up", "top", "north": return Vector2(0, -offset.y)
		"down", "bottom", "south": return Vector2(0, offset.y)
	return Vector2(-offset.x, 0)

func _draw() -> void:
	var baseline := Vector2(pad, pad + ceilf(font.get_ascent(font_size)))
	for line in lines:
		if not line.is_empty():
			for radius in range(edge + soft, edge, -1):
				var glow := outline
				glow.a = clampf(150.0 * (1.0 - float(radius - edge) / (soft + 1)), 16, 160) / 255.0
				for direction in RING:
					draw_string(font, baseline + direction * radius, line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, glow)
			if edge > 0:
				for direction in RING:
					draw_string(font, baseline + direction * edge, line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, outline)
			draw_string(font, baseline, line, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, fill)
		baseline.y += advance

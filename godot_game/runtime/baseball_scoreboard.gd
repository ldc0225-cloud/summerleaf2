extends Node2D
## Original board dimensions are in the 640 design space and stay fixed on
## screen; only the foot anchor follows the stadium camera and tilt.
var game
var ui_font: Font
var boards: Array[Dictionary] = []
var lines: Array[String] = []

static func metrics(spec: Dictionary, style: Dictionary, tex: Texture2D) -> Vector2:
	var source := tex.get_size() if tex != null else Vector2.ZERO
	if source.x <= 16.0 and source.y <= 16.0:
		source = Vector2(32, 18)
	var zoom := maxf(0.25, float(spec.get("scoreboard_zoom", style.get("zoom", spec.get("zoom", 1.75)))))
	var dim := (source * zoom * 0.5).round()
	return Vector2(maxf(24.0, dim.x), maxf(16.0, dim.y))

static func color(value: Variant, fallback: Color, alpha: float) -> Color:
	if value is Array and value.size() >= 3:
		return Color8(int(value[0]), int(value[1]), int(value[2]), roundi(alpha * 255.0))
	return Color(fallback, alpha)

func update_for(activity) -> void:
	if not is_instance_valid(activity):
		hide()
		boards.clear()
		return
	boards = activity.scoreboards
	lines = activity.scoreboard_lines()
	visible = not boards.is_empty() and not lines.is_empty()
	if visible:
		queue_redraw()

func _draw() -> void:
	if ui_font == null or lines.is_empty():
		return
	for entry: Dictionary in boards:
		var actor: Variant = entry["actor"]
		if not is_instance_valid(actor) or not actor.visible:
			continue
		var style: Dictionary = entry["style"]
		var sprite: Texture2D = actor.visual.texture
		var size := metrics(actor.authored, style, sprite)
		var anchor: Vector2 = game._world_to_hud(actor.position).round()
		var rect := Rect2(anchor - Vector2(size.x * 0.5, size.y), size)
		if not Rect2(Vector2.ZERO, Vector2(320, 240)).intersects(rect):
			continue
		var alpha := clampf(float(style.get("alpha", 200.0)) / 255.0, 0.0, 1.0)
		var border := color(style.get("border_color"), Color8(210, 255, 220), alpha)
		var image := bool(style.get("use_image", true)) and sprite != null
		if image:
			draw_texture_rect(sprite, rect, false, Color(1, 1, 1, alpha))
		else:
			draw_rect(rect, color(style.get("fill_color"), Color8(24, 48, 40), alpha))
			draw_rect(rect, border, false, maxf(1.0, floorf(rect.size.x / 24.0)))
			var corner := str(style.get("corner_label", ""))
			if not corner.is_empty() and bool(style.get("show_corner_label", true)):
				draw_string(ui_font, rect.position + Vector2(4, 9), corner, HORIZONTAL_ALIGNMENT_LEFT, -1, 7, border)
		var pad := maxf(2.0, floorf(size.x / 16.0))
		var line_height := maxf(10.0, floorf((size.y - pad * 2.0) / float(lines.size())))
		var row := rect.position.y + pad + ui_font.get_ascent(9)
		for label: String in lines:
			var width := ui_font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 9).x
			var scale_ := minf(1.0, (size.x - pad * 2.0) / maxf(1.0, width))
			draw_set_transform(Vector2(rect.get_center().x - width * scale_ * 0.5, row), 0.0, Vector2.ONE * scale_)
			draw_string(ui_font, Vector2.ZERO, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color8(210, 255, 220))
			draw_set_transform(Vector2.ZERO)
			row += line_height

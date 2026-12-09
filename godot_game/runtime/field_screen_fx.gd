extends Node2D
## Screen effects from field.screen_fx and SCREEN_FX, composited beneath the field HUD.
const Vignette := preload("res://runtime/field_vignette.gdshader")
const SCREEN := Vector2(320, 240)
var settings: Dictionary = {}
var tone := ColorRect.new()
var vignette := ColorRect.new()
var flash_layer := ColorRect.new()
var rain_layer := Node2D.new()
var v_material := ShaderMaterial.new()
var flash_clock := 0.0
var shake_clock := 0.0
var shake := Vector2.ZERO
var rain_color := Color(0.71, 0.78, 1.0, 0.66)
var rain_velocity := Vector2.ZERO
var rain_length := 7.0
var drops := PackedVector2Array()
var segments := PackedVector2Array()
var rng := RandomNumberGenerator.new()

func setup() -> void:
	for part: ColorRect in [tone, vignette, flash_layer]:
		part.size = SCREEN
		part.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(part)
	v_material.shader = Vignette
	vignette.material = v_material
	vignette.color = Color.WHITE
	add_child(rain_layer)
	rain_layer.draw.connect(_draw_rain)
	rng.randomize()
	clear()

func clear() -> void:
	settings.clear()
	tone.hide()
	vignette.hide()
	flash_layer.hide()
	rain_layer.hide()
	drops.clear()
	segments.clear()
	shake = Vector2.ZERO
	flash_clock = 0.0
	shake_clock = 0.0

func configure(kind: String, step: Dictionary, enabled: bool) -> bool:
	if kind in ["all", "clear", "off", "none", "reset"]:
		clear()
		return true
	if kind not in ["rain", "flash", "shake", "vignette", "tone"]:
		return false
	if enabled:
		settings[kind] = step.duplicate()
	else:
		settings.erase(kind)
	match kind:
		"tone":
			var preset := str(step.get("preset", step.get("tone", step.get("white_balance", step.get("mode", "warm"))))).to_lower()
			var color := Color8(255, 210, 170)
			if preset in ["cool", "cold", "차가", "차가운", "blue"]:
				color = Color8(170, 205, 255)
			elif preset == "custom":
				color = _color(step.get("color"), color)
			color.a = _n(step, "strength", 0.32, 0.0, 1.0)
			tone.color = color
			tone.visible = enabled and preset not in ["neutral", "none", "off", "중립"]
		"vignette":
			v_material.set_shader_parameter("tint", _color(step.get("color"), Color.BLACK))
			v_material.set_shader_parameter("shape", Vector3(_n(step, "strength", 0.55, 0.0, 1.0),
				_n(step, "size", _n(step, "inner", 0.42, 0.0, 0.95), 0.0, 0.95),
				_n(step, "softness", 0.65, 0.05, 1.0)))
			vignette.visible = enabled
		"flash":
			flash_clock = 0.0
			flash_layer.visible = enabled
			if enabled:
				_update_flash(0.0)
		"shake":
			shake_clock = 0.0
			shake = Vector2.ZERO
		"rain":
			drops.clear()
			segments.clear()
			if enabled:
				_seed_rain(step)
			rain_layer.visible = enabled
			rain_layer.queue_redraw()
	return true

func _seed_rain(step: Dictionary) -> void:
	var angle := deg_to_rad(_n(step, "angle", _n(step, "rain_angle", 82.0, 0.0, 88.0), 0.0, 88.0))
	rain_velocity = Vector2(sin(angle), cos(angle)) * _n(step, "speed", 280.0, 20.0, 900.0)
	rain_length = _n(step, "drop_len", 7.0, 2.0, 24.0)
	rain_color = _color(step.get("color"), Color8(180, 200, 255))
	rain_color.a = _n(step, "alpha", _n(step, "rain_alpha", 170.0, 0.0, 255.0), 0.0, 255.0) / 255.0
	var count := clampi(int(_n(step, "density", 0.35, 0.0, 1.0) * SCREEN.x * SCREEN.y / 280.0), 0, 320)
	for _i in count:
		drops.append(Vector2(rng.randf_range(-rain_length, SCREEN.x), rng.randf_range(-rain_length, SCREEN.y)))
	segments.resize(drops.size() * 2)
	_update_rain(0.0)

func _update_rain(dt: float) -> void:
	var stride := rain_velocity * dt
	var direction := rain_velocity.normalized()
	var margin := maxf(2.0, rain_length)
	for i in drops.size():
		var head := drops[i] + stride
		if head.x > SCREEN.x + margin:
			head = Vector2(-margin, rng.randf_range(-margin, SCREEN.y))
		if head.y > SCREEN.y + margin:
			head = Vector2(rng.randf_range(-margin, SCREEN.x), -margin)
		drops[i] = head
		segments[i * 2] = head
		segments[i * 2 + 1] = head - direction * (rain_length + i % 3 - 1)
	rain_layer.queue_redraw()

func _draw_rain() -> void:
	if not segments.is_empty():
		rain_layer.draw_multiline(segments, rain_color, 1.0)

func _update_flash(dt: float) -> void:
	var spec: Dictionary = settings["flash"]
	flash_clock += dt
	var cycle := _n(spec, "cycle_sec", _n(spec, "speed", 0.7, 0.15, 30.0), 0.15, 30.0)
	var color := _color(spec.get("color"), Color.WHITE)
	color.a = (0.5 - 0.5 * cos(TAU * fposmod(flash_clock, cycle) / cycle)) * _n(spec, "alpha", 140, 0, 255) / 255.0
	flash_layer.color = color

func tick(dt: float) -> void:
	if settings.has("rain"):
		_update_rain(dt)
	if settings.has("flash"):
		_update_flash(dt)
	if settings.has("shake"):
		shake_clock += dt
		var spec: Dictionary = settings["shake"]
		var phase := shake_clock * _n(spec, "freq_hz", _n(spec, "freq", 14, 0.5, 60.0), 0.5, 60.0) * TAU
		var amp := _n(spec, "amp_px", _n(spec, "amp", 7, 0, 48.0), 0.0, 48.0)
		shake = Vector2(sin(phase), sin(phase * 1.37 + 0.65) * 0.55) * amp

static func _n(spec: Dictionary, key: String, fallback: float, lo: float, hi: float) -> float:
	var raw: Variant = spec.get(key, fallback)
	return clampf(float(raw) if str(raw).is_valid_float() else fallback, lo, hi)

static func _color(raw: Variant, fallback: Color) -> Color:
	var parts: Array = raw if raw is Array else Array(str(raw).split(","))
	if parts.size() == 3 and str(parts[0]).is_valid_int() and str(parts[1]).is_valid_int() and str(parts[2]).is_valid_int():
		return Color8(clampi(int(parts[0]), 0, 255), clampi(int(parts[1]), 0, 255), clampi(int(parts[2]), 0, 255))
	return fallback

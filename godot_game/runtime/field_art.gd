extends RefCounted
## Rendering conventions shared by the orthographic field and the track camera.
const MIN_TILT := 0.1
const DEFAULT_TILT := 0.5
const DEFAULT_SHEAR := 128.0
const HIDE_ALPHA := 150.0 / 255.0
const WALL_EPS := 0.05
# Inside the world viewport, above scene art (and cloud shadows), below the HUD.
const FOREGROUND_FX_Z := 1100

static func on(value: Variant) -> bool:
	if value is String:
		return str(value).strip_edges().to_lower() in ["1", "true", "t", "yes", "y", "on"]
	return bool(value)

static func number(value: Variant, fallback: float) -> float:
	if value is int or value is float:
		return float(value) if is_finite(float(value)) else fallback
	var text := str(value).strip_edges()
	return float(text) if text.is_valid_float() and is_finite(float(text)) else fallback

static func sprite_tilt(spec: Dictionary) -> float:
	return clampf(number(spec.get("sprite_tilt"), 1.0), 0.0, 1.0)

static func wall_angle(spec: Dictionary) -> float:
	return fposmod(number(spec.get("wall_angle"), 0.0), 360.0)

static func is_wall(spec: Dictionary) -> bool:
	var angle := wall_angle(spec)
	return on(spec.get("wall_3d", false)) or minf(angle, 360.0 - angle) > WALL_EPS

static func wall_axis(angle: float) -> Vector2:
	return Vector2.from_angle(deg_to_rad(angle))

static func sprite_basis(tilt: float, skew: float, extent: float, amount: float, upright: float, angle := 0.0, wall := false) -> Transform2D:
	var safe_tilt := maxf(0.01, tilt)
	var upright_height := lerpf(safe_tilt, 1.0, upright)
	var y_axis := Vector2(-skew if wall or upright >= 0.999 else 0.0, 1.0) * (amount * upright_height / safe_tilt)
	var x_axis := Vector2(amount, 0.0)
	if wall:
		x_axis = wall_axis(angle)
		# Pygame's integer column renderer leaves one pixel even for a side-on wall.
		var projected_width := x_axis.x + x_axis.y * skew
		var min_width := 1.0 / maxf(1.0, extent)
		if absf(projected_width) < min_width:
			x_axis.x += (min_width if projected_width >= 0.0 else -min_width) - projected_width
	return Transform2D(x_axis, y_axis, Vector2.ZERO)

static func visual_lift(height: float, tilt: float, skew: float) -> Vector2:
	return Vector2(-skew, 1.0) * (-height / maxf(0.01, tilt))

static func occludes(prop_at: Vector2, prop_layer: int, prop_height: float, bitmap: Vector2, actor_at: Vector2, actor_layer: int) -> bool:
	if not (actor_layer < prop_layer or (actor_layer == prop_layer and actor_at.y < prop_at.y)):
		return false
	if absf(prop_at.x - actor_at.x) >= floorf(bitmap.x * 0.5) * 0.8:
		return false
	var foot := prop_at.y - prop_height
	var waist := actor_at.y - 20.0
	return waist > foot - bitmap.y and waist < foot

static func backdrop_zone(at: Vector2, zones: Array) -> Dictionary:
	for row in zones:
		if not row is Dictionary:
			continue
		var r: Variant = row.get("rect")
		if not r is Array or r.size() != 4:
			continue
		var rect := Rect2(float(r[0]), float(r[1]), float(r[2]), float(r[3]))
		if rect.has_area() and rect.grow(0.01).has_point(at):
			return row
	return {}

static func tilt_target(step: Dictionary) -> float:
	if not on(step.get("on", true)):
		return 1.0
	var raw: Variant = step.get("strength")
	if raw == null or str(raw).strip_edges().is_empty():
		return clampf(number(step.get("factor"), DEFAULT_TILT), MIN_TILT, 1.0)
	return lerpf(1.0, MIN_TILT, clampf(number(raw, 1.0), 0.0, 1.0))

static func shear_target(step: Dictionary) -> float:
	if not on(step.get("on", true)):
		return 0.0
	var strength := clampf(number(step.get("strength", step.get("strength_mul", step.get("mul"))), 1.0), 0.0, 1.0)
	return clampf(number(step.get("px"), DEFAULT_SHEAR), 0.0, 256.0) * strength

static func tilt_origin_y(raster_height: float, flat_center_y: float, player_y: float, render_zoom: float, tilt: float, map_height: float) -> float:
	# Pygame y_transform = flat_y + (player_screen_y − flat_y) * (1 − tilt).
	var flat_origin := raster_height * 0.5 - flat_center_y * render_zoom
	var origin := flat_origin + player_y * render_zoom * (1.0 - tilt)
	if map_height > 0.0:
		origin = maxf(origin, raster_height - map_height * render_zoom * tilt)
	return origin

static func shear_basis(strength: float, tilt: float, render_zoom: float, raster_height: float, reverse: bool) -> float:
	# Source scales the configured top offset by projected map height / raster height.
	return (1.0 if reverse else -1.0) * strength * tilt * render_zoom / maxf(1.0, raster_height)

static func wall_span(eye: Vector2, look: Vector2, edge: Vector2, line: Vector2, near_clip: float) -> Vector2:
	# Return the visible u interval even when the center is behind the camera.
	var a := (edge - eye).dot(look)
	var b := (edge + line - eye).dot(look)
	if maxf(a, b) < near_clip:
		return Vector2(1.0, 0.0)
	if minf(a, b) >= near_clip:
		return Vector2(0.0, 1.0)
	var crossing := clampf((near_clip - a) / (b - a), 0.0, 1.0)
	return Vector2(crossing, 1.0) if a < near_clip else Vector2(0.0, crossing)

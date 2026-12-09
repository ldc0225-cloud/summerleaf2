extends RefCounted
## The circuit texture and billboard sprites use the same camera and projection.
const Ground := preload("res://runtime/mode7_ground.gdshader")
var size := Vector2(320, 240)
var origin := Vector2.ZERO
var forward := Vector2.RIGHT
var lateral := Vector2.DOWN
var horizon := 72.0
var camera_height := 90.0
var near := 30.0
var depth_mul := 165.0
var lateral_mul := 1.05
var ref_forward := 200.0
var player_pixel := Vector2(112, 190)
var billboard_scale := true
var min_scale := 0.05
var max_scale := 8.0
var sky := Color.html("#87ceeb")
var outside := Color.html("#259feb")

func setup(frame: Vector2i, eye: Vector2, heading: float, cfg := {}, strength := 1.0, reference := -1.0) -> void:
	var intensity := clampf(strength, 0.0, 1.0)
	size = Vector2(maxi(1, frame.x), maxi(2, frame.y))
	origin = eye
	forward = Vector2.from_angle(heading)
	lateral = Vector2(-forward.y, forward.x)
	horizon = clampf(roundf(size.y * float(cfg.get("horizon_frac", 0.30)) * intensity), 0, size.y - 2)
	camera_height = maxf(1.0, float(cfg.get("cam_h", 90.0)))
	near = maxf(0.5, float(cfg.get("near", 30.0)))
	depth_mul = maxf(0.000001, float(cfg.get("depth_mul", 165.0)) * maxf(intensity, 0.000001))
	lateral_mul = maxf(0.05, float(cfg.get("lateral_mul", 1.05)))
	ref_forward = maxf(near, float(cfg.get("camera_back", 200.0)) * intensity if reference < 0.0 else reference)
	player_pixel = Vector2(size.x * clampf(float(cfg.get("player_screen_x_frac", 0.35)), 0.05, 0.95),
		size.y - maxf(0.0, float(cfg.get("bottom_pad", 50.0))))
	var denom := player_pixel.y - horizon + near
	if cfg.get("pivot_fit", true) and denom > 1.0:
		depth_mul = clampf(denom * ref_forward / camera_height, 1.0, 2000.0)
	billboard_scale = bool(cfg.get("sprite_scale_enabled", true))
	min_scale = float(cfg.get("sprite_scale_min", 0.05))
	max_scale = float(cfg.get("sprite_scale_max", 8.0))

func project(pos: Vector2, height := 0.0, zoom := 1.0) -> Vector4:
	# x, y, scale, camera depth. Nonpositive scale means the sprite is behind the clip plane.
	var relative := pos - origin
	var depth := relative.dot(forward)
	if depth < maxf(1.0, near * 0.25):
		return Vector4(0.0, 0.0, 0.0, depth)
	var p := depth / depth_mul
	var scale := clampf(ref_forward / depth, minf(min_scale, max_scale), maxf(min_scale, max_scale)) if billboard_scale else 1.0
	return Vector4(player_pixel.x + relative.dot(lateral) / maxf(0.000001, p * lateral_mul),
		horizon + camera_height / maxf(0.000000001, p) - near - maxf(height, 0.0) * maxf(zoom, 0.000001) * scale, scale, depth)

func screen_to_world(pixel: Vector2) -> Vector2:
	var p := camera_height / maxf(near * 0.05, pixel.y - horizon + near)
	return origin + forward * (p * depth_mul) + lateral * ((pixel.x - player_pixel.x) * maxf(p * lateral_mul, 0.000001))

func material_for(map_texture: Texture2D) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = Ground
	mat.set_shader_parameter("track_art", map_texture)
	mat.set_shader_parameter("track_size", map_texture.get_size())
	update_material(mat)
	return mat

func update_material(mat: ShaderMaterial) -> void:
	mat.set_shader_parameter("raster_size", size)
	mat.set_shader_parameter("eye", origin)
	mat.set_shader_parameter("camera_forward", forward)
	mat.set_shader_parameter("camera_lateral", lateral)
	mat.set_shader_parameter("lens", Vector4(horizon, near, camera_height, player_pixel.x))
	mat.set_shader_parameter("stretch", Vector2(depth_mul, lateral_mul))
	mat.set_shader_parameter("sky_color", sky)
	mat.set_shader_parameter("outside_color", outside)

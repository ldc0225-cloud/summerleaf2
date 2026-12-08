extends Node2D
## Visual feasibility probe only: shares map data and art, not gameplay semantics.
var textures: Dictionary = {}
var camera := Camera2D.new()
var nodes := Node2D.new()
var actors: Array[Sprite2D] = []
var actor_frames: Array[Array] = []
var probe_frames := 0
var frame := 0
var elapsed := 0.0
var origin := Vector2(820, 2200)
var assets_root := ""
var missing: Array[String] = []

func load_json(path: String) -> Dictionary:
	var result: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	return result if result is Dictionary else {}

func sprite_texture(relative_path: String) -> Texture2D:
	if textures.has(relative_path):
		return textures[relative_path]
	var path := assets_root.path_join(relative_path)
	if not FileAccess.file_exists(path):
		missing.append(relative_path)
		textures[relative_path] = null
		return null
	var img := Image.load_from_file(path)
	var tex := ImageTexture.create_from_image(img) if img != null and not img.is_empty() else null
	textures[relative_path] = tex
	return tex

func sprite_at(tex: Texture2D, feet: Vector2, layer: int) -> Sprite2D:
	var sprite := Sprite2D.new()
	sprite.texture = tex
	sprite.position = feet
	sprite.offset.y = -tex.get_height() / 2.0
	sprite.z_index = clampi(layer, -4095, 4095)
	nodes.add_child(sprite)
	return sprite

func _ready() -> void:
	var root := ProjectSettings.globalize_path("res://").path_join("../..").simplify_path()
	texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	for flag: String in OS.get_cmdline_user_args():
		if flag.begins_with("--frames="):
			probe_frames = flag.get_slice("=", 1).to_int()
		elif flag.begins_with("--repo="):
			root = flag.trim_prefix("--repo=").simplify_path()
	assets_root = root.path_join("assets")
	var maps := load_json(root.path_join("world_data.json"))
	var definitions := load_json(root.path_join("object_defs.json"))
	var scene: Dictionary = maps.get("bg_jjangpu", {})
	var bg_tex := sprite_texture("images/bg/" + String(scene.get("bg_img", "")))
	if bg_tex == null or definitions.is_empty():
		push_error("Could not load the original scene data.")
		get_tree().quit(1)
		return
	var bg := Sprite2D.new()
	bg.texture = bg_tex
	bg.centered = false
	bg.z_index = -4096
	add_child(bg)
	nodes.y_sort_enabled = true
	add_child(nodes)
	var count := 0
	for entry: Dictionary in scene.get("objects", []):
		var name_key: String = entry.get("name", "")
		var spec: Dictionary = definitions.get(name_key, {})
		var source: String = spec.get("path", "")
		var xy: Array = entry.get("pos", [])
		if source.is_empty() or xy.size() < 2:
			continue
		var tex := sprite_texture(source)
		if tex == null:
			continue
		var prop := sprite_at(tex, Vector2(xy[0], xy[1]), int(entry.get("layer", spec.get("layer", 0))))
		prop.offset.y -= float(entry.get("height", 0))
		count += 1
	for actor_id: String in ["summer_k", "rockie_k", "hyeon_k", "igyeong_k", "dani_k", "yuha_k", "ppiyak_a"]:
		var folder := "images/character/" + actor_id + "/walk_left"
		var files := DirAccess.get_files_at(assets_root.path_join(folder))
		var animation: Array[Texture2D] = []
		for file: String in files:
			if file.begins_with("walk_left_") and file.ends_with(".png"):
				var tex := sprite_texture(folder.path_join(file))
				if tex != null:
					animation.append(tex)
		if animation.is_empty():
			continue
		actor_frames.append(animation)
		actors.append(sprite_at(animation[0], origin, 0))
		actors[-1].flip_h = true
	camera.position = origin
	add_child(camera)
	camera.make_current()
	print("JJANG_RENDER_PROBE props=", count, " actors=", actors.size(), " textures=", textures.size(), " unresolved=", missing)
	if count == 0 or actors.is_empty():
		get_tree().quit(1)

func _process(delta: float) -> void:
	elapsed += delta
	frame += 1
	var t := elapsed if probe_frames == 0 else frame / 60.0
	camera.position = origin + Vector2(sin(t * 0.8) * 150.0, sin(t * 0.3) * 55.0)
	for i: int in actors.size():
		var actor := actors[i]
		var animation := actor_frames[i]
		actor.texture = animation[int(t * 8.0) % animation.size()]
		actor.offset.y = -actor.texture.get_height() / 2.0
		actor.position = camera.position + Vector2((i - 3) * 27 + sin(t + i) * 15.0, 35.0 + sin(t * 1.3 + i) * 23.0)
	if probe_frames > 0 and frame >= probe_frames:
		print("JJANG_RENDER_PROBE frames=", frame)
		get_tree().quit()

extends RefCounted
## Read-only source of truth: JSON + assets emitted by the existing editor.
const IMAGE_EXTS := ["png", "jpg", "jpeg", "webp"]
var root := ""
var maps: Dictionary
var objects: Dictionary
var characters: Dictionary
var events: Dictionary
var fishing_ponds: Dictionary
var bullfrog_defaults: Dictionary
var lotus_cross_defaults: Dictionary
var swing_defaults: Dictionary
var baseball_defaults: Dictionary
var racing_settings: Dictionary
var overlay_profiles: Dictionary
var manifest: Dictionary
var music_alias: Dictionary
var images: Dictionary
var textures: Dictionary
var derived_poses: Dictionary
var missing: Dictionary
var mask_order: Array[String] = []
var background_order: Array[String] = []

func boot(use_source := false) -> bool:
	if not use_source and FileAccess.file_exists("res://content/world_data.json"):
		root = "res://content"
	else:
		root = ProjectSettings.globalize_path("res://").path_join("..").simplify_path()
	overlay_profiles = json("ui.state.json")
	maps = json("world_data.json")
	objects = json("object_defs.json")
	characters = json("char_defs.json")
	events = json("events.json")
	fishing_ponds = json("fishing_ponds.json")
	bullfrog_defaults = json("bullfrog_defaults.json")
	lotus_cross_defaults = json("lotus_cross_defaults.json")
	swing_defaults = json("swing_defaults.json")
	baseball_defaults = json("baseball_defaults.json")
	racing_settings = json("racing_defaults.json")
	manifest = json("asset_manifest.json") if FileAccess.file_exists(root.path_join("asset_manifest.json")) else {}
	music_alias = _read_music_catalog()
	return not maps.is_empty() and not events.is_empty() and not characters.is_empty()

func racing_config(map_id: String) -> Dictionary:
	var spec: Dictionary = maps.get(map_id, {})
	if racing_settings.is_empty() or not spec.get("racing") is Dictionary:
		return {}
	var cfg: Dictionary = racing_settings.get("defaults", {}).duplicate(true)
	cfg.merge(spec["racing"], true)
	return cfg

func json(file: String) -> Dictionary:
	var path := root.path_join(file)
	if not FileAccess.file_exists(path):
		return {}
	var raw := FileAccess.get_file_as_string(path).trim_prefix("\ufeff")
	var result: Variant = JSON.parse_string(raw)
	return result if result is Dictionary else {}

func event(event_id: String) -> Dictionary:
	for group: String in ["LOCAL", "GLOBAL", "SYNC", "FRAGMENTS"]:
		var catalog: Dictionary = events.get(group, {})
		if catalog.has(event_id):
			return catalog[event_id]
	return {}

func asset(relative: String) -> String:
	return root.path_join("assets").path_join(relative)

func font(relative: String = "fonts/NanumGothic.ttf") -> Font:
	var path := asset(relative)
	if ResourceLoader.exists(path, "FontFile"):
		return load(path)
	var font_file := FontFile.new()
	if font_file.load_dynamic_font(path) == OK:
		return font_file
	return ThemeDB.fallback_font

func texture(relative: String) -> Texture2D:
	if relative.is_empty():
		return null
	if textures.has(relative):
		return textures[relative]
	var path := asset(relative)
	var tex: Texture2D
	if ResourceLoader.exists(path, "Texture2D"):
		tex = load(path)
	elif FileAccess.file_exists(path):
		var img := Image.load_from_file(path)
		if img != null and not img.is_empty():
			tex = ImageTexture.create_from_image(img)
	if tex == null:
		missing[relative] = true
	textures[relative] = tex
	if relative.begins_with("images/bg/"):
		background_order.append(relative)
		while background_order.size() > 3:
			textures.erase(background_order.pop_front())
	return tex

func mask(relative: String) -> Image:
	if images.has(relative):
		mask_order.erase(relative)
		mask_order.append(relative)
		return images[relative]
	var path := asset(relative)
	var img: Image
	var raw := root.path_join("masks").path_join(relative + ".maskbytes")
	if FileAccess.file_exists(raw):
		var original := Image.new()
		if original.load_png_from_buffer(FileAccess.get_file_as_bytes(raw)) == OK:
			img = original
	elif ResourceLoader.exists(path, "Texture2D"):
		var tex: Texture2D = load(path)
		if tex != null:
			img = tex.get_image()
	elif FileAccess.file_exists(path):
		img = Image.load_from_file(path)
	if img != null and img.is_compressed() and img.decompress() != OK:
		return null
	images[relative] = img
	mask_order.append(relative)
	while mask_order.size() > 2:
		images.erase(mask_order.pop_front())
	return img

func folder(relative: String) -> PackedStringArray:
	if manifest.has(relative):
		return PackedStringArray(manifest[relative])
	if not manifest.is_empty() or not DirAccess.dir_exists_absolute(asset(relative)):
		return PackedStringArray()
	var files := DirAccess.get_files_at(asset(relative))
	return files

func _frame_order(a: String, b: String) -> bool:
	var ka := a.get_basename().get_slice("_", a.get_basename().get_slice_count("_") - 1)
	var kb := b.get_basename().get_slice("_", b.get_basename().get_slice_count("_") - 1)
	return ka.to_int() < kb.to_int() if ka.is_valid_int() and kb.is_valid_int() and ka != kb else a < b

func frames_in(folder_name: String, prefix: String = "") -> Array[Texture2D]:
	var names: Array[String] = []
	for file: String in folder(folder_name):
		if file.get_extension().to_lower() in IMAGE_EXTS and file.begins_with(prefix):
			names.append(file)
	names.sort_custom(_frame_order)
	var frames: Array[Texture2D] = []
	for name: String in names:
		var tex := texture(folder_name.path_join(name))
		if tex != null:
			frames.append(tex)
	return frames

func _pose_frames(base: String, set_name: String) -> Array[Texture2D]:
	var frames := frames_in(base.path_join(set_name))
	return frames_in(base, set_name + "_") if frames.is_empty() else frames

func actor_frames(actor_id: String, anim: String, right: bool) -> Dictionary:
	var base := "images/character".path_join(actor_id)
	var frames := _pose_frames(base, anim + ("_right" if right else "_left"))
	var flip := false
	if frames.is_empty() and right:
		frames = _pose_frames(base, anim + "_left")
		flip = not frames.is_empty()
	if frames.is_empty():
		frames = frames_in(base.path_join(anim))
	if frames.is_empty() and anim in ["falldown", "tickle"]:
		frames = _derived_pose_frames(base, anim)
		if not frames.is_empty():
			return {"frames": frames, "flip": right, "offset_y": 20.0 if anim == "falldown" else 0.0}
	if frames.is_empty() and anim == "run":
		return actor_frames(actor_id, "walk", right)
	if frames.is_empty() and anim != "idle":
		return actor_frames(actor_id, "idle", right)
	return {"frames": frames, "flip": flip}

func _derived_pose_frames(base: String, anim: String) -> Array[Texture2D]:
	var key := base + ":" + anim
	if derived_poses.has(key):
		return derived_poses[key]
	# The Pygame recipes derive these poses from the artist's existing art.
	# Build them on demand once per character, never on the draw path.
	var source: Array[Texture2D] = []
	if anim == "falldown":
		var idle := _pose_frames(base, "idle_left")
		var seat := _pose_frames(base, "seat_idle_left")
		if seat.is_empty():
			seat = idle
		for group: Array[Texture2D] in [seat, idle]:
			if not group.is_empty():
				source.append(group[mini(group.size() - 1, 4)])
	else:
		source = _pose_frames(base, "run_left")
		if source.is_empty():
			source = _pose_frames(base, "walk_left")
	var frames: Array[Texture2D] = []
	for texture: Texture2D in source:
		var source_image := texture.get_image()
		if source_image == null or source_image.is_empty():
			continue
		# The headless rendering backend can share the cached Image.
		var original := source_image.duplicate() as Image
		if original.is_compressed() and original.decompress() != OK:
			continue
		original.convert(Image.FORMAT_RGBA8)
		var before := original.get_size()
		original.rotate_90(CLOCKWISE)
		var after := original.get_size()
		var offset := Vector2i(before.x >> 1, before.y - 1) - Vector2i(after.x >> 1, after.y - 1)
		var min_corner := offset.min(Vector2i.ZERO)
		var size := before.max(offset + after) - min_corner
		var canvas := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGBA8)
		canvas.blit_rect(original, Rect2i(Vector2i.ZERO, after), offset - min_corner)
		frames.append(ImageTexture.create_from_image(canvas))
	derived_poses[key] = frames
	return frames

func object_frames(spec: Dictionary) -> Array[Texture2D]:
	var path := str(spec.get("path", ""))
	var result: Array[Texture2D] = []
	if path.is_empty():
		return result
	if path.get_extension().is_empty():
		result = frames_in(path)
		if not result.is_empty():
			return result
	var base := path.get_file().get_basename()
	var marker := base.rfind("_")
	if marker >= 0 and (base.substr(marker + 1).is_valid_int() or base.ends_with("_")):
		result = frames_in(path.get_base_dir(), base.substr(0, marker + 1))
	if result.is_empty():
		var tex := texture(path)
		if tex != null:
			result.append(tex)
	return result

func _read_music_catalog() -> Dictionary:
	var catalog := json("music_assets.json")
	if catalog.is_empty():
		# Previously staged packs contain only ID -> filename pairs.
		return json("music_alias.json")
	var aliases := {}
	for id in catalog:
		var entry: Variant = catalog[id]
		var name := ""
		if entry is String:
			name = entry.strip_edges()
		elif entry is Dictionary:
			for key in ["file", "path", "name"]:
				if entry.get(key) != null and not str(entry[key]).strip_edges().is_empty():
					name = str(entry[key]).strip_edges()
					break
		if not str(id).strip_edges().is_empty() and not name.is_empty():
			aliases[str(id).strip_edges()] = name
	return aliases

func audio(key: String) -> AudioStream:
	var name := str(music_alias.get(key, key)).replace("\\", "/")
	if not name.get_extension().to_lower() in ["mp3", "ogg", "wav"]:
		name += ".mp3"
	# Keep both catalog entries and bare filename cues inside shipped assets.
	if name.is_absolute_path() or ".." in name.split("/"):
		return null
	var path := asset(name.trim_prefix("assets/") if name.begins_with("assets/") else "musics/" + name)
	if ResourceLoader.exists(path, "AudioStream"):
		return load(path)
	if FileAccess.file_exists(path) and name.get_extension().to_lower() == "mp3":
		var mp3 := AudioStreamMP3.new()
		mp3.data = FileAccess.get_file_as_bytes(path)
		return mp3
	return null

static func vec(raw: Variant, fallback: Vector2 = Vector2.ZERO) -> Vector2:
	if raw is Array and raw.size() >= 2 and (raw[0] is int or raw[0] is float) and (raw[1] is int or raw[1] is float):
		return Vector2(float(raw[0]), float(raw[1]))
	return fallback

# Nonnegative cells are walkable and retain the same layer numbers as Pygame.
const MASK_OUTSIDE := -3
const MASK_DITCH := -2
const MASK_WALL := -1

static func terrain_layer(image: Image, p: Vector2) -> int:
	var q := Vector2i(p)
	if image == null or not Rect2i(Vector2i.ZERO, image.get_size()).has_point(q):
		return MASK_OUTSIDE
	var c := image.get_pixelv(q)
	var r := c.r8
	var g := c.g8
	var b := c.b8
	if r <= 90 and g <= 90 and b >= 200:
		return MASK_DITCH
	if r > 180 and g > 180 and b > 180:
		return 0
	if r > g and r > b:
		return 1
	if g > r and g > b:
		return 2
	if b > r and b > g:
		return 3
	return MASK_WALL

static func terrain(image: Image, p: Vector2) -> String:
	match terrain_layer(image, p):
		MASK_OUTSIDE: return "oob"
		MASK_DITCH: return "ditch"
		MASK_WALL: return "wall"
		_: return "walk"
